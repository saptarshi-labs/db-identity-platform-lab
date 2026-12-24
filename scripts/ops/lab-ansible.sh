#!/bin/bash
# Deploys and validates the lab with Ansible from the control machine

cd "$(dirname "$0")/../../ansible" || exit 1
LOG_DIR=~/ansible-logs
mkdir -p "$LOG_DIR"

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
        log="$LOG_DIR/$env_name-redeploy-$group-$(date +%F-%H%M).log"
    else
        scope="all"
        limit=()
        log="$LOG_DIR/$env_name-deploy-$(date +%F-%H%M).log"
    fi

    echo ""
    echo "Step 1 of 6: servers in scope ($scope)" | tee "$log"
    ansible -i "$inv" "$scope" --list-hosts | tee -a "$log"

    echo ""
    echo "Step 2 of 6: checking every server is reachable" | tee -a "$log"
    ansible -i "$inv" "$scope" -m ping -o | tee -a "$log"
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        echo "Some servers are not reachable. Nothing was changed." | tee -a "$log"
        return
    fi

    echo ""
    echo "Step 3 of 6: dry run (shows what would change)" | tee -a "$log"
    ansible-playbook -i "$inv" site.yml --check --diff "${limit[@]}" | tee -a "$log"
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        echo "The dry run reported errors. On new servers this is normal for steps that depend on earlier ones." | tee -a "$log"
    fi

    echo ""
    read -rp "Step 4 of 6: apply these changes to $scope in $env_name? Type yes to continue: " ok
    if [ "$ok" != "yes" ]; then echo "Cancelled. Nothing was changed." | tee -a "$log"; return; fi
    if [ "$env_name" = "uat" ]; then
        read -rp "This changes UAT. Type uat to confirm: " ok2
        if [ "$ok2" != "uat" ]; then echo "Cancelled. Nothing was changed." | tee -a "$log"; return; fi
    fi

    echo ""
    echo "Step 5 of 6: applying" | tee -a "$log"
    ansible-playbook -i "$inv" site.yml "${limit[@]}" | tee -a "$log"
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        echo "Apply failed. See $log" | tee -a "$log"
        return
    fi

    echo ""
    echo "Step 6 of 6: validating" | tee -a "$log"
    ansible-playbook -i "$inv" validate.yml "${limit[@]}" | tee -a "$log"
    if [ "${PIPESTATUS[0]}" -ne 0 ]; then
        echo "Validation found problems. See $log" | tee -a "$log"
    else
        echo "Deploy and validation finished. Log: $log" | tee -a "$log"
    fi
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
            ;;
        0)
            break
            ;;
        *)
            echo "Invalid choice."
            ;;
    esac
done