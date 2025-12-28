#!/bin/bash

# Starknet node attestation monitor
# Verifies that the node is publishing attestations by checking events from the last ~2264 blocks (2 epochs)

# Configuration defaults (will be set after loading .env)
# These will be set with defaults later if not defined in .env or environment
ATTESTATION_CONTRACT="0x010398fe631af9ab2311840432d507bf7ef4b959ae967f1507928f5afe888a99"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Path to .env file (can be overridden with --env-file)
ENV_FILE=".env"

# Function to load environment variables from .env file
load_env() {
    local env_file="${1:-.env}"
    
    if [ -f "$env_file" ]; then
        # Read the .env file line by line
        while IFS= read -r line || [ -n "$line" ]; do
            # Skip empty lines and comments
            if [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]]; then
                continue
            fi
            
            # Check if line contains a valid variable assignment
            if [[ "$line" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=[[:space:]]*(.*)[[:space:]]*$ ]]; then
                local var_name="${BASH_REMATCH[1]}"
                local var_value="${BASH_REMATCH[2]}"
                
                # Remove surrounding quotes if present (both single and double)
                if [[ "$var_value" =~ ^\"(.*)\"$ ]] || [[ "$var_value" =~ ^\'(.*)\'$ ]]; then
                    var_value="${BASH_REMATCH[1]}"
                fi
                
                # Only set if not already set (allows environment to override .env)
                if [ -z "${!var_name+x}" ]; then
                    export "$var_name=$var_value"
                fi
            fi
        done < "$env_file"
        
        echo "[INFO] Loaded environment from $env_file"
        echo $VERBOSE
    fi
}

# Function to log verbose messages
log_verbose() {
    if [ "$VERBOSE" = "1" ]; then
        echo "[DEBUG] $1" >&2
    fi
}

# Function to log info messages
log_info() {
    echo "[INFO] $1"
}

# Function to log error messages
log_error() {
    echo -e "${RED}[ERROR] $1${NC}" >&2
}

# Function to log success messages
log_success() {
    echo -e "${GREEN}[SUCCESS] $1${NC}"
}

# Function to log warning messages
log_warning() {
    echo -e "${YELLOW}[WARNING] $1${NC}"
}

# Function to get the latest block number
get_latest_block() {
    local response
    response=$(curl -s -X POST "$RPC_ENDPOINT" \
        -H "accept: application/json" \
        -H "content-type: application/json" \
        -d '{
            "id": 1,
            "jsonrpc": "2.0",
            "method": "starknet_blockNumber",
            "params": []
        }')
    
    if [ $? -ne 0 ]; then
        log_error "Failed to connect to RPC endpoint"
        return 1
    fi
    
    local block_number
    block_number=$(echo "$response" | jq -r '.result // empty')
    
    if [ -z "$block_number" ]; then
        log_error "Failed to get block number from response"
        log_verbose "Response: $response"
        return 1
    fi
    
    echo "$block_number"
}

# Function to get attestation events for a block range
get_attestation_events() {
    local from_block=$1
    local to_block=$2
    
    log_verbose "Fetching events from block $from_block to $to_block"
    
    local response
    response=$(curl -s -X POST "$RPC_ENDPOINT" \
        -H "accept: application/json" \
        -H "content-type: application/json" \
        -d "{
            \"id\": 1,
            \"jsonrpc\": \"2.0\",
            \"method\": \"starknet_getEvents\",
            \"params\": [{
                \"from_block\": {\"block_number\": $from_block},
                \"to_block\": {\"block_number\": $to_block},
                \"chunk_size\": 100,
                \"keys\": [[], [\"$VALIDATOR_ADDRESS\"]],
                \"address\": \"$ATTESTATION_CONTRACT\"
            }]
        }")
    
    if [ $? -ne 0 ]; then
        log_error "Failed to fetch events"
        return 1
    fi
    
    echo "$response"
}

# Function to filter events by validator address
filter_validator_events() {
    local events_json=$1
    local validator_addr=$2
    
    # Extract events where the validator address is in the keys array (typically second element)
    # The keys[1] contains the validator address for attestation events
    echo "$events_json" | jq --arg validator "$validator_addr" '
        .result.events // [] | 
        map(select(
            .keys[1] // "" | ascii_downcase == ($validator | ascii_downcase)
        ))
    '
}

# Function to get block timestamp
get_block_timestamp() {
    local block_number=$1
    
    local response
    response=$(curl -s -X POST "$RPC_ENDPOINT" \
        -H "accept: application/json" \
        -H "content-type: application/json" \
        -d "{
            \"id\": 1,
            \"jsonrpc\": \"2.0\",
            \"method\": \"starknet_getBlockWithTxHashes\",
            \"params\": [{\"block_number\": $block_number}]
        }")
    
    if [ $? -ne 0 ]; then
        return 1
    fi
    
    echo "$response" | jq -r '.result.timestamp // empty'
}

# Function to calculate time difference in human readable format
calculate_time_ago() {
    local timestamp=$1
    local current_time=$(date +%s)
    local diff=$((current_time - timestamp))
    
    if [ $diff -lt 60 ]; then
        echo "${diff} seconds"
    elif [ $diff -lt 3600 ]; then
        local minutes=$((diff / 60))
        echo "${minutes} minutes"
    elif [ $diff -lt 86400 ]; then
        local hours=$((diff / 3600))
        local remaining_minutes=$(((diff % 3600) / 60))
        if [ $remaining_minutes -gt 0 ]; then
            echo "${hours} hours ${remaining_minutes} minutes"
        else
            echo "${hours} hours"
        fi
    else
        local days=$((diff / 86400))
        local remaining_hours=$(((diff % 86400) / 3600))
        if [ $remaining_hours -gt 0 ]; then
            echo "${days} days ${remaining_hours} hours"
        else
            echo "${days} days"
        fi
    fi
}


# Function to send Telegram notification
send_telegram_notification() {
    local message=$1
    local error_type=${2:-"general"}
    
    if [ -z "$TELEGRAM_BOT_TOKEN" ] || [ -z "$TELEGRAM_CHAT_ID" ]; then
        return 0
    fi
    
    # Check rate limiting
    if [ -f "$STATE_FILE" ] && [ "$TELEGRAM_RATE_LIMIT" -gt 0 ]; then
        local last_notification=$(grep "^${error_type}:" "$STATE_FILE" 2>/dev/null | cut -d: -f2)
        if [ -n "$last_notification" ]; then
            local current_time=$(date +%s)
            local time_diff=$((current_time - last_notification))
            if [ "$time_diff" -lt "$TELEGRAM_RATE_LIMIT" ]; then
                log_verbose "Skipping Telegram notification (rate limited, last sent $time_diff seconds ago)"
                return 0
            fi
        fi
    fi
    
    # Format message with markdown
    local formatted_message="🚨 *Starknet Monitor Alert*
    
${message}

_Host: $(hostname)_
_Time: $(date '+%Y-%m-%d %H:%M:%S %Z')_"
    
    # Send notification
    local response
    response=$(curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
        -d "chat_id=${TELEGRAM_CHAT_ID}" \
        -d "text=${formatted_message}" \
        -d "parse_mode=Markdown" 2>&1)
    
    local curl_exit=$?
    
    # Check if request was successful
    if [ $curl_exit -eq 0 ]; then
        # Check Telegram API response
        local ok=$(echo "$response" | jq -r '.ok // false' 2>/dev/null)
        if [ "$ok" = "true" ]; then
            # Update state file with last notification time
            if [ "$TELEGRAM_RATE_LIMIT" -gt 0 ]; then
                mkdir -p "$(dirname "$STATE_FILE")"
                if [ -f "$STATE_FILE" ]; then
                    grep -v "^${error_type}:" "$STATE_FILE" > "${STATE_FILE}.tmp" 2>/dev/null || true
                    mv "${STATE_FILE}.tmp" "$STATE_FILE"
                fi
                echo "${error_type}:$(date +%s)" >> "$STATE_FILE"
            fi
            log_verbose "Telegram notification sent successfully"
        else
            # Extract error message from response
            local error_msg=$(echo "$response" | jq -r '.description // "Unknown error"' 2>/dev/null)
            log_warning "Telegram API error: $error_msg"
            log_verbose "Full Telegram response: $response"
        fi
    else
        log_warning "Failed to send Telegram notification (curl exit code: $curl_exit)"
    fi
}

# Function to send success notification (used after recovery)
send_recovery_notification() {
    local message=$1
    
    if [ -z "$TELEGRAM_BOT_TOKEN" ] || [ -z "$TELEGRAM_CHAT_ID" ]; then
        return 0
    fi
    
    # Check if there was a previous error state
    if [ ! -f "$STATE_FILE" ] || [ ! -s "$STATE_FILE" ]; then
        return 0  # No previous error, no recovery notification needed
    fi
    
    local formatted_message="✅ *Starknet Monitor Recovery*
    
${message}

_Host: $(hostname)_
_Time: $(date '+%Y-%m-%d %H:%M:%S %Z')_"
    
    local response
    response=$(curl -s -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
        -d "chat_id=${TELEGRAM_CHAT_ID}" \
        -d "text=${formatted_message}" \
        -d "parse_mode=Markdown" 2>&1)
    
    # Check Telegram API response
    local ok=$(echo "$response" | jq -r '.ok // false' 2>/dev/null)
    if [ "$ok" = "true" ]; then
        log_verbose "Recovery notification sent successfully"
    else
        local error_msg=$(echo "$response" | jq -r '.description // "Unknown error"' 2>/dev/null)
        log_warning "Failed to send recovery notification: $error_msg"
        log_verbose "Full Telegram response: $response"
    fi
    
    # Clear state file on recovery
    > "$STATE_FILE"
}

# Main monitoring function
main() {
    log_info "Starting Starknet attestation monitor"
    log_info "RPC Endpoint: $RPC_ENDPOINT"
    log_info "Attestation Contract: $ATTESTATION_CONTRACT"
    log_info "Validator Address: $VALIDATOR_ADDRESS"
    log_info "Blocks to check: $BLOCKS_TO_CHECK"
    
    # Step 1: Get latest block number
    log_info "Fetching latest block number..."
    LATEST_BLOCK=$(get_latest_block)
    
    if [ $? -ne 0 ] || [ -z "$LATEST_BLOCK" ]; then
        log_error "Failed to get latest block number"
        send_telegram_notification "Failed to connect to RPC endpoint or get latest block number.

Error: Could not retrieve block number" "rpc_error"
        exit 1
    fi
    
    log_info "Latest block: $LATEST_BLOCK"
    
    # Step 2: Calculate block range
    FROM_BLOCK=$((LATEST_BLOCK - BLOCKS_TO_CHECK))
    if [ $FROM_BLOCK -lt 0 ]; then
        FROM_BLOCK=0
    fi
    
    log_info "Checking blocks from $FROM_BLOCK to $LATEST_BLOCK"
    
    # Step 3: Get attestation events
    log_info "Fetching attestation events..."
    EVENTS_RESPONSE=$(get_attestation_events "$FROM_BLOCK" "$LATEST_BLOCK")
    
    if [ $? -ne 0 ]; then
        log_error "Failed to fetch events"
        send_telegram_notification "Failed to fetch attestation events.

Block range: ${FROM_BLOCK} to ${LATEST_BLOCK}" "fetch_error"
        exit 1
    fi
    
    # Check for errors in response
    ERROR=$(echo "$EVENTS_RESPONSE" | jq -r '.error // empty')
    if [ -n "$ERROR" ]; then
        log_error "RPC error: $ERROR"
        send_telegram_notification "RPC error while fetching events: ${ERROR}

Block range: ${FROM_BLOCK} to ${LATEST_BLOCK}" "rpc_error"
        exit 1
    fi
    
    # Step 4: Extract and count all events
    TOTAL_EVENTS=$(echo "$EVENTS_RESPONSE" | jq '.result.events // [] | length')
    log_info "Total events found: $TOTAL_EVENTS"
    
    if [ "$TOTAL_EVENTS" -eq 0 ]; then
        log_warning "No attestation events found in the last $BLOCKS_TO_CHECK blocks"
        log_warning "This may indicate your validator is not attesting"
        send_telegram_notification "⚠️ No attestation events found in the last ${BLOCKS_TO_CHECK} blocks!

This may indicate a problem with:
• Your validator not attesting
• The attestation contract
• Network synchronization

Latest block: ${LATEST_BLOCK}
Validator: ${VALIDATOR_ADDRESS}" "no_events"
        exit 1
    fi
    
    # Step 5: Filter events for our validator
    VALIDATOR_EVENTS=$(filter_validator_events "$EVENTS_RESPONSE" "$VALIDATOR_ADDRESS")
    VALIDATOR_EVENT_COUNT=$(echo "$VALIDATOR_EVENTS" | jq 'length')
    
    # Ensure we have a valid number
    if [ -z "$VALIDATOR_EVENT_COUNT" ] || [ "$VALIDATOR_EVENT_COUNT" = "null" ]; then
        VALIDATOR_EVENT_COUNT=0
    fi
    
    log_info "Events from your validator: $VALIDATOR_EVENT_COUNT"
    
    if [ "$VALIDATOR_EVENT_COUNT" -eq 0 ] || [ "$VALIDATOR_EVENT_COUNT" = "0" ]; then
        log_warning "No attestations found from your validator address"
        log_warning "Found $TOTAL_EVENTS events total, but none from $VALIDATOR_ADDRESS"
        
        # Try to get info about the last known attestation
        LAST_KNOWN_INFO=""
        if [ "$VERBOSE" = "1" ]; then
            log_verbose "Sample events (first 5):"
            echo "$EVENTS_RESPONSE" | jq '.result.events[0:5]' >&2
            log_verbose "Event keys being checked:"
            echo "$EVENTS_RESPONSE" | jq '.result.events[0:5] | .[].keys[1]' >&2
        fi
        
        send_telegram_notification "❌ No attestations found from your validator!

Found ${TOTAL_EVENTS} total attestation events, but none from your validator.

Validator: ${VALIDATOR_ADDRESS}
Checked blocks: ${FROM_BLOCK} to ${LATEST_BLOCK} (${BLOCKS_TO_CHECK} blocks)

Your validator may be:
• Offline or not synced
• Not selected for attestation
• Having configuration issues" "no_validator_attestations"
        
        exit 1
    fi
    
    # Step 6: Get the most recent attestation block number and timestamp
    LATEST_ATTESTATION_BLOCK=$(echo "$VALIDATOR_EVENTS" | jq -r '.[].block_number' | sort -nr | head -1)
    
    if [ -n "$LATEST_ATTESTATION_BLOCK" ] && [ "$LATEST_ATTESTATION_BLOCK" != "null" ]; then
        log_verbose "Latest attestation block: $LATEST_ATTESTATION_BLOCK"
        
        # Get the timestamp of the latest attestation
        LATEST_ATTESTATION_TIMESTAMP=$(get_block_timestamp "$LATEST_ATTESTATION_BLOCK")
        
        if [ -n "$LATEST_ATTESTATION_TIMESTAMP" ] && [ "$LATEST_ATTESTATION_TIMESTAMP" != "null" ]; then
            TIME_AGO=$(calculate_time_ago "$LATEST_ATTESTATION_TIMESTAMP")
            ATTESTATION_INFO=" (last attestation: ${TIME_AGO} ago in block #${LATEST_ATTESTATION_BLOCK})"
        else
            ATTESTATION_INFO=" (last attestation: block #${LATEST_ATTESTATION_BLOCK})"
        fi
    else
        ATTESTATION_INFO=""
    fi
    
    # Step 7: Success - attestations found
    log_success "Validator is attesting correctly!"
    log_success "Found $VALIDATOR_EVENT_COUNT attestation(s) in the last $BLOCKS_TO_CHECK blocks${ATTESTATION_INFO}"
    
    # Send recovery notification if enabled
    send_recovery_notification "Validator is attesting correctly!

Found ${VALIDATOR_EVENT_COUNT} attestation(s) in the last ${BLOCKS_TO_CHECK} blocks${ATTESTATION_INFO}

Validator: ${VALIDATOR_ADDRESS}"
    
    if [ "$VERBOSE" = "1" ]; then
        log_verbose "Validator events details:"
        echo "$VALIDATOR_EVENTS" | jq '.' >&2
        
        # Show block numbers of attestations
        log_verbose "Attestation block numbers:"
        echo "$VALIDATOR_EVENTS" | jq -r '.[].block_number // "unknown"' | sort -nu >&2
    fi
    
    exit 0
}

# Load .env file before parsing command line arguments
load_env "$ENV_FILE"

# Set default values for variables not defined in .env or environment
RPC_ENDPOINT="${RPC_ENDPOINT:-http://localhost:6060/rpc/v0_9}"
VALIDATOR_ADDRESS="${VALIDATOR_ADDRESS:-}"
BLOCKS_TO_CHECK="${BLOCKS_TO_CHECK:-2264}"  # ~2 epochs
VERBOSE="${VERBOSE:-0}"
TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:-}"
TELEGRAM_RATE_LIMIT="${TELEGRAM_RATE_LIMIT:-3600}"  # Minimum seconds between same error notifications
STATE_FILE="${STATE_FILE:-/tmp/starknet_monitor.state}"

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -v|--verbose)
            VERBOSE=1
            shift
            ;;
        -e|--endpoint)
            RPC_ENDPOINT="$2"
            shift 2
            ;;
        -a|--address)
            VALIDATOR_ADDRESS="$2"
            shift 2
            ;;
        -b|--blocks)
            BLOCKS_TO_CHECK="$2"
            shift 2
            ;;
        -t|--telegram-token)
            TELEGRAM_BOT_TOKEN="$2"
            shift 2
            ;;
        -c|--telegram-chat)
            TELEGRAM_CHAT_ID="$2"
            shift 2
            ;;
        --telegram-rate-limit)
            TELEGRAM_RATE_LIMIT="$2"
            shift 2
            ;;
        --env-file)
            ENV_FILE="$2"
            # Re-load the env file with the new path
            load_env "$ENV_FILE"
            shift 2
            ;;
        -h|--help)
            echo "Usage: $0 [OPTIONS]"
            echo ""
            echo "Monitor Starknet node attestations"
            echo ""
            echo "Options:"
            echo "  -v, --verbose                 Enable verbose output"
            echo "  -e, --endpoint URL            RPC endpoint (default: http://localhost:6060/rpc/v0_8)"
            echo "  -a, --address ADDR            Validator address to monitor"
            echo "  -b, --blocks NUM              Number of blocks to check (default: 2264)"
            echo "  -t, --telegram-token TOKEN    Telegram bot token (enables notifications)"
            echo "  -c, --telegram-chat CHAT_ID   Telegram chat ID for notifications"
            echo "  --telegram-notify-success     Also send notifications on success/recovery"
            echo "  --telegram-rate-limit SECS    Minimum seconds between same error notifications (default: 3600)"
            echo "  --env-file FILE               Path to .env file (default: .env)"
            echo "  -h, --help                    Show this help message"
            echo ""
            echo "Environment variables (can also be set in .env file):"
            echo "  RPC_ENDPOINT              RPC endpoint URL"
            echo "  VALIDATOR_ADDRESS         Validator address to monitor"
            echo "  BLOCKS_TO_CHECK           Number of blocks to check"
            echo "  VERBOSE                   Set to 1 for verbose output"
            echo "  TELEGRAM_BOT_TOKEN        Telegram bot token"
            echo "  TELEGRAM_CHAT_ID          Telegram chat ID"
            echo "  TELEGRAM_RATE_LIMIT       Rate limit in seconds (default: 3600)"
            exit 0
            ;;
        *)
            log_error "Unknown option: $1"
            echo "Use -h or --help for usage information"
            exit 1
            ;;
    esac
done

# Check for required tools
if ! command -v jq &> /dev/null; then
    log_error "jq is required but not installed. Please install jq first."
    exit 1
fi

if ! command -v curl &> /dev/null; then
    log_error "curl is required but not installed. Please install curl first."
    exit 1
fi

# Check for required parameters
if [ -z "$VALIDATOR_ADDRESS" ]; then
    log_error "Validator address is required but not provided"
    echo "Set VALIDATOR_ADDRESS environment variable or use -a/--address option"
    echo "Use -h or --help for usage information"
    exit 1
fi

# Run main function
main