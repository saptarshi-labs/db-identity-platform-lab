#!/bin/bash
# Deploys and validates the lab with Ansible from the control machine

cd "$(dirname "$0")/../../ansible" || exit 1
LOG_DIR=~/ansible-logs
mkdir -p "$LOG_DIR"
dry_out="$LOG_DIR/.dry-run.tmp"
apply_out="$LOG_DIR/.apply.tmp"
validate_out="$LOG_DIR/.validate.tmp"

# Lists the tasks that changed something, from an Ansible output file
changed_tasks() {
    awk '/^(TASK|RUNNING HANDLER) \[/ {t=$0; sub(/^[A-Z ]+\[/, "", t); sub(/\] \**$/, "", t)} /^changed: / {print "  - " t}' "$1" | awk '!seen[$0]++'
}

# Lists the tasks that failed, from an Ansible output file
failed_tasks() {
    awk '/^(TASK|RUNNING HANDLER) \[/ {t=$0; sub(/^[A-Z ]+\[/, "", t); sub(/\] \**$/, "", t)} /^fatal: / {print "  - " t}' "$1" | awk '!seen[$0]++'
}

# Lists the check results written by validate.yml
check_results() {
    grep -E '^ +msg: ' "$1" | sed -E 's/^ +msg: /  - /'
}

# Pick the environment from the inventory files
inventories=(inventory/*.yml)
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

# Deploy to all servers (no group given) or to one group, in a fixed safe order
deploy() {
    group="$1"
    if [ -n "$group" ]; then
        scope="$group"
        limit=(--limit "$group" --tags "common,$group")
        action="Re-deploy one group ($group)"
        log="$LOG_DIR/$env_name-redeploy-$group-$(date +%F-%H%M).log"
    else
        scope="all"
        limit=()
        action="Deploy (all servers)"
        log="$LOG_DIR/$env_name-deploy-$(date +%F-%H%M).log"
    fi
    hosts=$(ansible -i "$inv" "$scope" --list-hosts 2>/dev/null | tail -n +2 | xargs)

    echo ""
    echo "Step 1 of 6: servers in scope ($scope)" | tee "$log"
    echo "  $hosts" | tee -a "$log"

    echo ""
    echo "Step 2 of 6: checking every server is reachable" | tee -a "$log"
    ansible -i "$inv" "$scope" -m ping -o | tee -a "$log"
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        echo "Some servers are not reachable. Nothing was changed." | tee -a "$log"
        return
    fi

    echo ""
    echo "Step 3 of 6: dry run (shows what would change)" | tee -a "$log"
    ansible-playbook -i "$inv" site.yml --check --diff "${limit[@]}" | tee "$dry_out"
    dry_rc=${PIPESTATUS[0]}
    cat "$dry_out" >> "$log"
    planned=$(changed_tasks "$dry_out")
    {
        echo ""
        echo "Planned changes:"
        if [ -z "$planned" ]; then echo "  none, everything is already in place"; else echo "$planned"; fi
        if [ "$dry_rc" -ne 0 ]; then
            echo "The dry run reported errors. On new servers this is normal for steps that depend on earlier ones."
        fi
    } | tee -a "$log"

    echo ""
    read -rp "Step 4 of 6: apply these changes to $scope in $env_name? Type yes to continue: " ok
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
    changes=$(changed_tasks "$apply_out")

    if [ "$apply_rc" -ne 0 ]; then
        {
            echo ""
            echo "==================== Summary ===================="
            echo "Environment : $env_name"
            echo "Action      : $action"
            echo "Servers     : $hosts"
            echo ""
            echo "Failed at:"
            failed_tasks "$apply_out"
            echo ""
            echo "Changes made before the failure:"
            if [ -z "$changes" ]; then echo "  none"; else echo "$changes"; fi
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
        echo ""
        echo "==================== Summary ===================="
        echo "Environment : $env_name"
        echo "Action      : $action"
        echo "Servers     : $hosts"
        echo ""
        echo "Changes made:"
        if [ -z "$changes" ]; then echo "  none, everything was already in place"; else echo "$changes"; fi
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

while true; do
    echo ""
    echo "Environment: $env_name"
    echo "1 = Deploy, 2 = Re-deploy one group, 3 = Validate, 0 = Exit"
    read -rp "Enter your choice: " choice

    case "$choice" in
        1)
            deploy ""
            ;;
        2)
            ansible-inventory -i "$inv" --graph
            read -rp "Group to re-deploy (for example mongodb): " group
            if [ -z "$group" ]; then echo "Cancelled."; continue; fi
            deploy "$group"
            ;;
        3)
            log="$LOG_DIR/$env_name-validate-$(date +%F-%H%M).log"
            ansible-playbook -i "$inv" validate.yml | tee "$log"
            validate_rc=${PIPESTATUS[0]}
            {
                echo ""
                echo "==================== Summary ===================="
                echo "Environment : $env_name"
                echo "Action      : Validate (all servers)"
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
            ;;
        0)
            break
            ;;
        *)
            echo "Invalid choice."
            ;;
    esac
done
