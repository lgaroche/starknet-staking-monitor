# Starknet Attestation Monitor

A Bash script that monitors your Starknet validator node to verify it's publishing attestations correctly. The script checks for attestation events from your validator address in the last ~2 epochs (2264 blocks by default) and can send Telegram notifications when issues are detected.

> [!CAUTION]
> **Disclaimer**: This script was developed using Claude AI and is provided "as-is" for educational and experimental purposes. Use at your own risk. No warranty or guarantee of functionality is provided. Always review and test the code thoroughly before using in production environments.

## Features

- ✅ Monitors validator attestation activity
- 🔔 Telegram notifications for issues and recovery
- 📊 Detailed logging with verbose mode
- ⚙️ Flexible configuration via environment variables or command-line options
- 🚀 Rate limiting for notifications to prevent spam

## Requirements

- `jq` - JSON processor
- `curl` - HTTP client
- Access to a Starknet RPC endpoint

## Installation

1. Clone or download the script:
```bash
chmod +x monitor_attestations.sh
```

2. Install dependencies:
```bash
# Ubuntu/Debian
sudo apt install jq curl

# macOS
brew install jq curl

# CentOS/RHEL
sudo yum install jq curl
```

## Configuration

### Method 1: Environment File (.env)

Copy `.env.exemple` or create a `.env` file in the same directory as the script:

```bash
# Required
VALIDATOR_ADDRESS=0x1234567890abcdef1234567890abcdef12345678

# Optional
RPC_ENDPOINT=http://localhost:6060/rpc/v0_9
BLOCKS_TO_CHECK=2264
VERBOSE=0

# Telegram notifications (optional)
TELEGRAM_BOT_TOKEN=your_bot_token_here
TELEGRAM_CHAT_ID=your_chat_id_here
TELEGRAM_RATE_LIMIT=3600
```

### Method 2: Command Line Options

```bash
./monitor_attestations.sh \
  --address 0x1234567890abcdef1234567890abcdef12345678 \
  --endpoint http://localhost:6060/rpc/v0_9 \
  --blocks 2264 \
  --verbose
```

### Method 3: Environment Variables

```bash
export VALIDATOR_ADDRESS=0x1234567890abcdef1234567890abcdef12345678
export RPC_ENDPOINT=http://localhost:6060/rpc/v0_9
./monitor_attestations.sh
```

## Configuration Options

| Option | Environment Variable | Default | Description |
|--------|---------------------|---------|-------------|
| `-a, --address` | `VALIDATOR_ADDRESS` | *Required* | Your validator's address to monitor |
| `-e, --endpoint` | `RPC_ENDPOINT` | `http://localhost:6060/rpc/v0_9` | Starknet RPC endpoint URL |
| `-b, --blocks` | `BLOCKS_TO_CHECK` | `2264` | Number of recent blocks to check (~2 epochs) |
| `-v, --verbose` | `VERBOSE` | `0` | Enable detailed logging (set to `1`) |
| `--env-file` | N/A | `.env` | Path to environment file |

### Telegram Notifications

| Option | Environment Variable | Default | Description |
|--------|---------------------|---------|-------------|
| `-t, --telegram-token` | `TELEGRAM_BOT_TOKEN` | None | Telegram bot token for notifications |
| `-c, --telegram-chat` | `TELEGRAM_CHAT_ID` | None | Telegram chat ID for notifications |
| `--telegram-rate-limit` | `TELEGRAM_RATE_LIMIT` | `3600` | Minimum seconds between same error notifications |

## Usage Examples

### Basic Usage
```bash
# Using .env file
./monitor_attestations.sh

# Using command line
./monitor_attestations.sh --address 0x1234... --verbose
```

### With Custom RPC Endpoint
```bash
./monitor_attestations.sh \
  --address 0x1234567890abcdef1234567890abcdef12345678 \
  --endpoint https://starknet-mainnet.g.alchemy.com/v2/your-api-key
```

### Continuous Monitoring
```bash
# Check every 10 minutes
while true; do
  ./monitor_attestations.sh
  sleep 600
done
```

### Using with Cron
```bash
# Add to crontab to run every 10 minutes
*/10 * * * * /path/to/monitor_attestations.sh
```

## Setting Up Telegram Notifications

1. **Create a Telegram Bot:**
   - Message @BotFather on Telegram
   - Use `/newbot` command and follow instructions
   - Save the bot token

2. **Get Your Chat ID:**
   - Message your bot
   - Visit `https://api.telegram.org/bot<YOUR_BOT_TOKEN>/getUpdates`
   - Find your chat ID in the response

3. **Configure the script:**
   ```bash
   TELEGRAM_BOT_TOKEN=123456789:ABCdefGHIjklMNOpqrsTUVwxyz
   TELEGRAM_CHAT_ID=123456789
   ```

## Output Examples

### Success
```
[INFO] Starting Starknet attestation monitor
[INFO] RPC Endpoint: http://localhost:6060/rpc/v0_9
[INFO] Latest block: 485230
[INFO] Checking blocks from 482966 to 485230
[INFO] Total events found: 142
[INFO] Events from your validator: 3
[SUCCESS] Validator is attesting correctly!
[SUCCESS] Found 3 attestation(s) in the last 2264 blocks (last attestation: 2 hours 15 minutes ago in block #485180)
```

### No Attestations Found
```
[WARNING] No attestations found from your validator address
[ERROR] No attestations found from your validator!
```

### Verbose Mode
```bash
./monitor_attestations.sh --verbose
```
Shows additional debug information including API responses and event details.

## Troubleshooting

### Common Issues

1. **"jq is required but not installed"**
   - Install jq: `sudo apt install jq` (Ubuntu) or `brew install jq` (macOS)

2. **"Failed to connect to RPC endpoint"**
   - Check if your RPC endpoint is correct and accessible
   - Verify your node is running and synchronized

3. **"No attestations found"**
   - Your validator might not be selected for attestation in recent blocks
   - Check if your validator is properly configured and staked
   - Verify the validator address is correct

4. **Telegram notifications not working**
   - Verify bot token and chat ID are correct
   - Check if the bot has permission to send messages
   - Review the script logs for Telegram API errors

### Exit Codes

- `0`: Success - attestations found
- `1`: Error - no attestations, RPC issues, or configuration problems

## Advanced Configuration

### State File

The script uses a state file (`/tmp/starknet_monitor.state` by default) to track notification timing and prevent spam. You can customize this with the `STATE_FILE` environment variable.

### Rate Limiting

Telegram notifications are rate-limited to prevent spam. The same error type won't be sent more frequently than the configured rate limit (default: 1 hour).

## Security Notes

- Keep your Telegram bot token secure
- Don't commit `.env` files with sensitive information to version control
- Use environment-specific configuration files for different deployments
