#!/bin/bash

############################################
# AWS EBS Snapshot Bulk Deletion Script
# Safe, Controlled, and Interrupt-Aware
############################################

set -o pipefail

# ---------- CONFIG ----------
INPUT_FILE="$1"
DRY_RUN="$2"
LOG_FILE="snapshot_deletion_$(date +%Y%m%d_%H%M%S).log"

# ---------- INTERRUPTION HANDLER ----------
trap 'echo -e "\n[INTERRUPTED] Script stopped by user."; exit 130' INT

# ---------- VALIDATION ----------
if [[ -z "$INPUT_FILE" ]]; then
    echo "Usage: $0 <snapshot-id-file> [--dry-run]"
    exit 1
fi

if [[ ! -f "$INPUT_FILE" ]]; then
    echo "[ERROR] File not found: $INPUT_FILE"
    exit 1
fi

echo "----------------------------------------" | tee -a "$LOG_FILE"
echo "Snapshot Deletion Started: $(date)" | tee -a "$LOG_FILE"
echo "Input File: $INPUT_FILE" | tee -a "$LOG_FILE"
[[ "$DRY_RUN" == "--dry-run" ]] && echo "Mode: DRY RUN (no deletions)" | tee -a "$LOG_FILE"
echo "----------------------------------------" | tee -a "$LOG_FILE"

# ---------- ACCOUNT CHECK ----------
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)

if [[ -z "$ACCOUNT_ID" ]]; then
    echo "[ERROR] Unable to determine AWS account. Check credentials."
    exit 1
fi

echo "AWS Account: $ACCOUNT_ID" | tee -a "$LOG_FILE"
echo "" | tee -a "$LOG_FILE"

# ---------- MAIN LOOP ----------
while read -r SNAPSHOT_ID; do

    # Skip empty lines or comments
    [[ -z "$SNAPSHOT_ID" || "$SNAPSHOT_ID" =~ ^# ]] && continue

    echo "Processing: $SNAPSHOT_ID"

    # Validate snapshot exists and belongs to this account
    SNAP_INFO=$(aws ec2 describe-snapshots \
        --snapshot-ids "$SNAPSHOT_ID" \
        --query "Snapshots[0].OwnerId" \
        --output text 2>/dev/null)

    if [[ $? -ne 0 || "$SNAP_INFO" == "None" ]]; then
        echo "[ERROR] Snapshot not found or inaccessible: $SNAPSHOT_ID" | tee -a "$LOG_FILE"
        continue
    fi

    if [[ "$SNAP_INFO" != "$ACCOUNT_ID" ]]; then
        echo "[SKIPPED] Not owned by this account: $SNAPSHOT_ID" | tee -a "$LOG_FILE"
        continue
    fi

    if [[ "$DRY_RUN" == "--dry-run" ]]; then
        echo "[DRY RUN] Would delete: $SNAPSHOT_ID" | tee -a "$LOG_FILE"
        continue
    fi

    # Attempt deletion
    aws ec2 delete-snapshot --snapshot-id "$SNAPSHOT_ID" 2>>"$LOG_FILE"

    if [[ $? -eq 0 ]]; then
        echo "[SUCCESS] Deleted: $SNAPSHOT_ID" | tee -a "$LOG_FILE"
    else
        echo "[FAILED] Could not delete: $SNAPSHOT_ID (see log)" | tee -a "$LOG_FILE"
    fi

done < "$INPUT_FILE"

echo ""
echo "----------------------------------------" | tee -a "$LOG_FILE"
echo "Snapshot Deletion Completed: $(date)" | tee -a "$LOG_FILE"
echo "Log File: $LOG_FILE"
echo "----------------------------------------"
