#!/bin/bash

############################################
# Production AMI Cleanup Script
# Deregisters AMIs + Deletes Snapshots Atomically
############################################

set -euo pipefail

INPUT_FILE="${1:-}"
DRY_RUN_MODE="${2:-}"
AWS_REGION="${AWS_REGION:-$(aws configure get region 2>/dev/null || true)}"
AWS_REGION="${AWS_REGION:-us-east-1}"

LOG_FILE="ami_cleanup_$(date +%Y%m%d_%H%M%S).log"

log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" | tee -a "$LOG_FILE"
}

trap 'log "[INTERRUPTED] Script stopped by user."; exit 130' INT

# ---------- VALIDATION ----------
if [[ -z "$INPUT_FILE" ]]; then
    echo "Usage: $0 <ami-id-file> [--dry-run]"
    exit 1
fi

if [[ ! -f "$INPUT_FILE" ]]; then
    log "[ERROR] File not found: $INPUT_FILE"
    exit 1
fi

log "AMI Cleanup Started"
log "Input File: $INPUT_FILE"
log "AWS Region: $AWS_REGION"

if [[ "$DRY_RUN_MODE" == "--dry-run" ]]; then
    log "Mode: DRY RUN (AWS CLI permission validation enabled)"
fi

ACCOUNT_ID=$(aws sts get-caller-identity \
    --region "$AWS_REGION" \
    --query Account \
    --output text)

log "AWS Account: $ACCOUNT_ID"
log "----------------------------------------"

# ---------- MAIN LOOP ----------
while read -r AMI_ID; do

    [[ -z "$AMI_ID" || "$AMI_ID" =~ ^# ]] && continue

    log "Processing AMI: $AMI_ID"

    # Validate AMI exists & owned
    OWNER_ID=$(aws ec2 describe-images \
        --image-ids "$AMI_ID" \
        --region "$AWS_REGION" \
        --query "Images[0].OwnerId" \
        --output text 2>/dev/null || echo "NOT_FOUND")

    if [[ "$OWNER_ID" == "NOT_FOUND" || "$OWNER_ID" == "None" ]]; then
        log "[ERROR] AMI not found: $AMI_ID"
        continue
    fi

    if [[ "$OWNER_ID" != "$ACCOUNT_ID" ]]; then
        log "[SKIPPED] Not owned by this account: $AMI_ID"
        continue
    fi

    # --------- AWS CLI DRY RUN PERMISSION CHECK ----------
    if [[ "$DRY_RUN_MODE" == "--dry-run" ]]; then

        if aws ec2 deregister-image \
            --image-id "$AMI_ID" \
            --delete-associated-snapshots \
            --dry-run \
            --region "$AWS_REGION" 2>&1 | grep -q "DryRunOperation"; then

            log "[DRY RUN OK] Permissions validated for: $AMI_ID"

        else
            log "[ERROR] Permission validation failed for: $AMI_ID"
        fi

        continue
    fi

    # --------- ACTUAL DELETION ----------
    log "Deregistering AMI + deleting snapshots: $AMI_ID"

    if aws ec2 deregister-image \
        --image-id "$AMI_ID" \
        --delete-associated-snapshots \
        --region "$AWS_REGION" >>"$LOG_FILE" 2>&1; then

        log "[SUCCESS] Fully removed AMI and associated snapshots: $AMI_ID"

    else
        log "[FAILED] Could not deregister AMI: $AMI_ID"
        log "Check log file for AWS error message."
    fi

    log "----------------------------------------"

done < "$INPUT_FILE"

log "Cleanup Completed"
log "Log File: $LOG_FILE"
