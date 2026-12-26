#!/bin/bash
# Deploys and validates the lab with Ansible from the control machine

cd "$(dirname "$0")/../../ansible" || exit 1
LOG_DIR=~/ansible-logs
mkdir -p "$LOG_DIR"
dry_out="$LOG_DIR/.dry-run.tmp"
apply_out="$LOG_DIR/.apply.tmp"
validate_out="$LOG_DIR/.validate.tmp"

# Lists the tasks that changed something, grouped by server
changed_by_server() {
    awk '
        /^(TASK|RUNNING HANDLER) \[/ { t = $0; sub(/^[A-Z ]+\[/, "", t); sub(/\] \**$/, "", t) }
        /^changed: \[/ {
            h = $0; sub(/^changed: \[/, "", h); sub(/\].*/, "", h)
            if (!(h in seen_host)) { seen_host[h] = 1; hosts[++n] = h }
            if (!((h, t) in seen_task)) { seen_task[h, t] = 1; lines[h] = lines[h] "    - " t "\n" }
        }
        END {
            if (n == 0) { print "  nothing changed"; exit }
            for (i = 1; i <= n; i++) { print "  " hosts[i]; printf "%s", lines[hosts[i]] }
        }
    ' "$1"
}

# Counts, per role, the tasks that were already in place and the ones skipped
in_place_by_role() {
    awk '
        /^(TASK|RUNNING HANDLER) \[/ {
            t = $0; sub(/^[A-Z ]+\[/, "", t); sub(/\] \**$/, "", t)
            if (t !~ / : /) { t = ""; next }
            if (!(t in seen)) { seen[t] = 1; tasks[++n] = t }
        }
        t != "" && /^changed: \[/ { st[t] = "changed" }
        t != "" && /^ok: \[/ && st[t] != "changed" { st[t] = "ok" }
        t != "" && /^skipping: \[/ && st[t] == "" { st[t] = "skipped" }
        END {
            for (i = 1; i <= n; i++) {
                r = tasks[i]; sub(/ : .*/, "", r)
                if (!(r in seen_role)) { seen_role[r] = 1; roles[++m] = r }
                if (st[tasks[i]] == "ok") ok[r]++
                if (st[tasks[i]] == "skipped") sk[r]++
            }
            for (j = 1; j <= m; j++) {
                r = roles[j]
                line = sprintf("  %-11s: %d tasks", r, ok[r])
                if (sk[r] > 0) line = line " (" sk[r] " skipped, not needed this time)"
                print line
            }
        }
    ' "$1"
}

# Lists the tasks that failed
failed_tasks() {
    awk '/^(TASK|RUNNING HANDLER) \[/ {t=$0; sub(/^[A-Z ]+\[/, "", t); sub(/\] \**$/, "", t)} /^(fatal|failed): / {print "  - " t}' "$1" | awk '!seen[$0]++'
}

# Lists the check results written by validate.yml, with the server name in front
check_results() {
    awk -v q="'" '
        function flush() {
            if (m != "") {
                if (substr(m, 1, 1) == q) m = substr(m, 2, length(m) - 2)
                gsub(q q, q, m)
                print "  - " h ": " s m
                m = ""
            }
        }
        /^(ok|fatal|failed): \[/ {
            flush()
            h = $0; sub(/^[a-z]+: \[/, "", h); sub(/\].*/, "", h)
            s = ($1 == "ok:") ? "" : "FAILED: "
            inmsg = 0
            next
        }
        /^    msg: / { flush(); m = $0; sub(/^    msg: /, "", m); inmsg = 1; next }
        inmsg && /^      +[^ ]/ { t = $0; sub(/^ +/, "", t); m = m " " t; next }
        { inmsg = 0; flush() }
        END { flush() }
    ' "$1"
}

# Lists the groups left out of this run, with their servers
not_included() {
    if [ -z "$excluded" ]; then
        echo "  none"
        return
    fi
    for g in $excluded; do
        echo "  $g ($(ansible -i "$inv" "$g" --list-hosts 2>/dev/null | tail -n +2 | xargs | sed 's/ /, /g'))"
    done
}

# Asks which groups to include and works out the scope of the run
choose_groups() {
    all_groups=$(ansible-inventory -i "$inv" --graph | grep -o '@[A-Za-z0-9_]*' | tr -d '@' | grep -vxE 'all|ungrouped|databases' | xargs)
    group_list=($all_groups)

    echo ""
    echo "Groups in this environment:"
    for i in "${!group_list[@]}"; do
        echo "  $((i + 1)). ${group_list[$i]}"
    done
    read -rp "Groups to include, comma-separated numbers (press Enter for all): " answer
    answer=$(echo "$answer" | tr -d ' ')

    if [ -z "$answer" ]; then
        selected="$all_groups"
        pattern="all"
        limit=()
    else
        selected=""
        for n in ${answer//,/ }; do
            if ! [[ "$n" =~ ^[0-9]+$ ]] || [ "$n" -lt 1 ] || [ "$n" -gt "${#group_list[@]}" ]; then
                echo "Unknown group number: $n"
                echo "Nothing was run."
                return 1
            fi
            selected="$selected ${group_list[$((n - 1))]}"
        done
        selected=$(echo $selected | tr ' ' '\n' | awk '!seen[$0]++' | xargs)
        names="${selected// /,}"
        pattern="$names"
        limit=(--limit "$names" --tags "common,$names")
    fi

    excluded=""
    for g in $all_groups; do
        echo " $selected " | grep -q " $g " || excluded="$excluded $g"
    done
    excluded=$(echo $excluded)
    groups_text="${selected// /, }"
    log_name="${selected// /-}"
    hosts=$(ansible -i "$inv" "$pattern" --list-hosts 2>/dev/null | tail -n +2 | xargs | sed 's/ /, /g')
}

# Prints the first lines of every summary
summary_header() {
    echo ""
    echo "==================== Summary ===================="
    echo "Environment : $env_name"
    echo "Action      : $1"
    echo "Groups      : $groups_text"
    echo "Servers     : $hosts"
}

# Choose where to apply: this machine, or other servers
echo "Where to apply:"
echo "  1. Local machine (this machine)"
echo "  2. Target machine (other servers, over SSH)"
read -rp "Select: " where

case "$where" in
    1)
        inv="inventory/local.yml"
        if [ ! -f "$inv" ]; then
            echo "No local inventory on this machine ($inv)."
            exit 1
        fi
        env_name="local"
        ;;
    2)
        inventories=()
        for f in inventory/*.yml; do
            [ -f "$f" ] && [ "$(basename "$f")" != "local.yml" ] && inventories+=("$f")
        done
        if [ "${#inventories[@]}" -eq 0 ]; then
            echo "No target environments found in inventory/."
            exit 1
        fi
        echo ""
        echo "Environments:"
        for i in "${!inventories[@]}"; do
            echo "  $((i + 1)). $(basename "${inventories[$i]}" .yml)"
        done
        read -rp "Select an environment: " pick
        inv="${inventories[$((pick - 1))]}"
        if [ -z "$pick" ] || [ ! -f "$inv" ]; then
            echo "Invalid choice."
            exit 1
        fi
        env_name=$(basename "$inv" .yml)
        ;;
    *)
        echo "Invalid choice."
        exit 1
        ;;
esac

# Deploy the chosen groups, in a fixed safe order
deploy() {
    log="$LOG_DIR/$env_name-deploy-$log_name-$(date +%F-%H%M).log"

    echo ""
    echo "Step 1 of 6: servers in scope" | tee "$log"
    echo "  Groups  : $groups_text" | tee -a "$log"
    echo "  Servers : $hosts" | tee -a "$log"

    echo ""
    echo "Step 2 of 6: checking every server is reachable" | tee -a "$log"
    ansible -i "$inv" "$pattern" -m ansible.builtin.setup -a "filter=ansible_hostname" -o | tee -a "$log"
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        echo "Some servers are not reachable. Nothing was changed." | tee -a "$log"
        return
    fi

    echo ""
    echo "Step 3 of 6: dry run (shows what would change)" | tee -a "$log"
    ansible-playbook -i "$inv" site.yml --check --diff "${limit[@]}" | tee "$dry_out"
    dry_rc=${PIPESTATUS[0]}
    cat "$dry_out" >> "$log"
    {
        echo ""
        echo "Planned changes:"
        changed_by_server "$dry_out"
        if [ "$dry_rc" -ne 0 ]; then
            echo "The dry run reported errors. On new servers this is normal for steps that depend on earlier ones."
        fi
    } | tee -a "$log"

    echo ""
    read -rp "Step 4 of 6: apply these changes? Type yes to continue: " ok
    if [ "$ok" != "yes" ]; then echo "Cancelled. Nothing was changed." | tee -a "$log"; return; fi
    if [ "$env_name" = "uat" ]; then
        read -rp "This changes UAT. Type uat to confirm: " ok2
        if [ "$ok2" != "uat" ]; then echo "Cancelled. Nothing was changed." | tee -a "$log"; return; fi
    fi

    echo ""
    echo "Step 5 of 6: applying" | tee -a "$log"
    ansible-playbook -i "$inv" site.yml "${limit[@]}" | tee "$apply_out"
    apply_rc=${PIPESTATUS[0]}
    cat "$apply_out" >> "$log"

    if [ "$apply_rc" -ne 0 ]; then
        {
            summary_header "Deploy"
            echo ""
            echo "Failed at:"
            failed_tasks "$apply_out"
            echo ""
            echo "Changed before the failure:"
            changed_by_server "$apply_out"
            echo ""
            echo "Not included in this run:"
            not_included
            echo ""
            echo "Result      : the apply failed, so validation was not run"
            echo "Log         : $log"
        } | tee -a "$log"
        return
    fi

    echo ""
    echo "Step 6 of 6: validating" | tee -a "$log"
    ansible-playbook -i "$inv" validate.yml "${limit[@]}" | tee "$validate_out"
    validate_rc=${PIPESTATUS[0]}
    cat "$validate_out" >> "$log"

    {
        summary_header "Deploy"
        echo ""
        echo "Changed:"
        changed_by_server "$apply_out"
        echo ""
        echo "Already in place (checked, no change needed):"
        in_place_by_role "$apply_out"
        echo ""
        echo "Not included in this run:"
        not_included
        echo ""
        echo "Checks:"
        check_results "$validate_out"
        echo ""
        if [ "$validate_rc" -eq 0 ]; then
            echo "Result      : deploy finished and all checks passed"
        else
            echo "Result      : deploy finished, but some checks failed (see Checks above)"
        fi
        echo "Log         : $log"
    } | tee -a "$log"
}

# Validate the chosen groups
validate() {
    log="$LOG_DIR/$env_name-validate-$log_name-$(date +%F-%H%M).log"
    ansible-playbook -i "$inv" validate.yml "${limit[@]}" | tee "$log"
    validate_rc=${PIPESTATUS[0]}
    {
        summary_header "Validate"
        echo ""
        echo "Not included in this run:"
        not_included
        echo ""
        echo "Checks:"
        check_results "$log"
        echo ""
        if [ "$validate_rc" -eq 0 ]; then
            echo "Result      : all checks passed"
        else
            echo "Result      : some checks failed (see Checks above)"
        fi
        echo "Log         : $log"
    } | tee -a "$log"
}

while true; do
    echo ""
    echo "Environment: $env_name"
    echo "1 = Deploy, 2 = Validate, 0 = Exit"
    read -rp "Enter your choice: " choice

    case "$choice" in
        1)
            choose_groups && deploy
            ;;
        2)
            choose_groups && validate
            ;;
        0)
            break
            ;;
        *)
            echo "Invalid choice."
            ;;
    esac
done
