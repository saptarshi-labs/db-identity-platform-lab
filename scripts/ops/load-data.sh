#!/bin/bash
# Loads data with Ansible from the control machine

cd "$(dirname "$0")/../../ansible" || exit 1
LOG_DIR=~/ansible-logs
mkdir -p "$LOG_DIR"
dry_out="$LOG_DIR/.load-dry-run.tmp"
apply_out="$LOG_DIR/.load-apply.tmp"
validate_out="$LOG_DIR/.load-validate.tmp"

# Lists the tasks that changed something
changed_tasks() {
    awk '/^(TASK|RUNNING HANDLER) \[/ {t=$0; sub(/^[A-Z ]+\[/, "", t); sub(/\] \**$/, "", t)} /^changed: / {print "  - " t}' "$1" | awk '!seen[$0]++'
}

# Lists the tasks that failed
failed_tasks() {
    awk '/^(TASK|RUNNING HANDLER) \[/ {t=$0; sub(/^[A-Z ]+\[/, "", t); sub(/\] \**$/, "", t)} /^(fatal|failed): / {print "  - " t}' "$1" | awk '!seen[$0]++'
}

# Counts the items of one task that were created (changed) and already there (ok)
item_counts() {
    awk -v task="$2" '
        /^TASK \[/ { t = $0; sub(/^TASK \[/, "", t); sub(/\] \**$/, "", t); inside = (t ~ task) }
        inside && /^changed: \[.*\(item=/ { c++ }
        inside && /^ok: \[.*\(item=/ { o++ }
        END { printf "%d created, %d already there\n", c, o }
    ' "$1"
}

# Lists the check results written by the validation playbook, with the server name in front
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

# Makes sure a master data file exists, offering to copy it from its example
need_file() {
    file="data/$1"
    if [ -f "$file" ]; then
        echo "Using $file"
        return 0
    fi
    if [ ! -f "$file.example" ]; then
        echo "Missing $file, and no $file.example to start from."
        return 1
    fi
    echo "Missing $file."
    read -rp "Create it from $file.example (the default example data)? Type yes to continue: " ok
    if [ "$ok" != "yes" ]; then echo "Cancelled. Nothing was loaded."; return 1; fi
    cp "$file.example" "$file"
    echo "Created $file from the example. Edit it to change the data, then run this again."
}

# Choose the action
echo "What do you want to do?"
echo "  1. Load data into AD"
echo "  0. Exit"
read -rp "Select: " action
case "$action" in
    1)
        action_name="Load data into AD"
        playbook="load-ad.yml"
        checks_tag="ad"
        data_file="staff.csv"
        count_task="Create the staff and service accounts"
        ;;
    0)
        exit 0
        ;;
    *)
        echo "Invalid choice."
        exit 1
        ;;
esac

# Choose where to apply: this machine, or other servers
echo ""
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

# The master data file
echo ""
need_file "$data_file" || exit 1

log="$LOG_DIR/$env_name-load-$checks_tag-$(date +%F-%H%M).log"
hosts=$(ansible -i "$inv" "$checks_tag" --list-hosts 2>/dev/null | tail -n +2 | xargs | sed 's/ /, /g')
if [ -z "$hosts" ]; then
    echo "No $checks_tag servers in $env_name. Nothing was loaded."
    exit 1
fi

echo ""
echo "Step 1 of 5: checking the servers are reachable ($hosts)" | tee "$log"
ansible -i "$inv" "$checks_tag" -m ansible.builtin.setup -a "filter=ansible_hostname" -o | tee -a "$log"
if [ "${PIPESTATUS[0]}" -ne 0 ]; then
    echo "Some servers are not reachable. Nothing was loaded." | tee -a "$log"
    exit 1
fi

echo ""
echo "Step 2 of 5: dry run (shows what would change)" | tee -a "$log"
ansible-playbook -i "$inv" "$playbook" --check | tee "$dry_out"
dry_rc=${PIPESTATUS[0]}
cat "$dry_out" >> "$log"
{
    echo ""
    echo "Planned changes:"
    planned=$(changed_tasks "$dry_out")
    if [ -z "$planned" ]; then echo "  none, everything is already in place"; else echo "$planned"; fi
    if [ "$dry_rc" -ne 0 ]; then
        echo "The dry run reported errors. On a first load this is normal for steps that need earlier ones (for example accounts joining groups not yet created)."
    fi
} | tee -a "$log"

echo ""
read -rp "Step 3 of 5: load this data into $env_name? Type yes to continue: " ok
if [ "$ok" != "yes" ]; then echo "Cancelled. Nothing was loaded." | tee -a "$log"; exit 0; fi
if [ "$env_name" = "uat" ]; then
    read -rp "This changes UAT. Type uat to confirm: " ok2
    if [ "$ok2" != "uat" ]; then echo "Cancelled. Nothing was loaded." | tee -a "$log"; exit 0; fi
fi

echo ""
echo "Step 4 of 5: loading" | tee -a "$log"
ansible-playbook -i "$inv" "$playbook" | tee "$apply_out"
apply_rc=${PIPESTATUS[0]}
cat "$apply_out" >> "$log"

if [ "$apply_rc" -ne 0 ]; then
    {
        echo ""
        echo "==================== Summary ===================="
        echo "Environment : $env_name"
        echo "Action      : $action_name"
        echo "Servers     : $hosts"
        echo "Data file   : data/$data_file"
        echo ""
        echo "Failed at:"
        failed_tasks "$apply_out"
        echo ""
        echo "Result      : the load failed, so validation was not run"
        echo "Log         : $log"
    } | tee -a "$log"
    exit 1
fi

echo ""
echo "Step 5 of 5: validating" | tee -a "$log"
ansible-playbook -i "$inv" validate-data.yml --tags "$checks_tag" | tee "$validate_out"
validate_rc=${PIPESTATUS[0]}
cat "$validate_out" >> "$log"

{
    echo ""
    echo "==================== Summary ===================="
    echo "Environment : $env_name"
    echo "Action      : $action_name"
    echo "Servers     : $hosts"
    echo "Data file   : data/$data_file"
    echo ""
    echo "Accounts    : $(item_counts "$apply_out" "$count_task")"
    echo ""
    echo "Changes made:"
    changes=$(changed_tasks "$apply_out")
    if [ -z "$changes" ]; then echo "  none, everything was already in place"; else echo "$changes"; fi
    echo ""
    echo "Checks:"
    check_results "$validate_out"
    echo ""
    if [ "$validate_rc" -eq 0 ]; then
        echo "Result      : load finished and all checks passed"
    else
        echo "Result      : load finished, but some checks failed (see Checks above)"
    fi
    echo "Log         : $log"
} | tee -a "$log"
