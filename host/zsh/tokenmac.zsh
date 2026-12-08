# ---- TOKEN MANAGEMENT HELPERS (macOS Keychain) ----

# Get token from Keychain
get_token() {
    local name="$1"
    if [[ -z "$name" ]]; then
        echo "Usage: get_token <name>"
        return 1
    fi

    security find-generic-password -a "$USER" -s "$name" -w 2>/dev/null
}

# Set token (fails if token already exists)
set_token() {
    local name="$1"
    local value="$2"

    if [[ -z "$name" || -z "$value" ]]; then
        echo "Usage: set_token <name> <value>"
        return 1
    fi

    security add-generic-password -a "$USER" -s "$name" -w "$value"
    echo "Token '$name' saved to Keychain."
}

# Update token (creates if not exists)
update_token() {
    local name="$1"
    local value="$2"

    if [[ -z "$name" || -z "$value" ]]; then
        echo "Usage: update_token <name> <value>"
        return 1
    fi

    security add-generic-password -a "$USER" -s "$name" -w "$value" -U
    echo "Token '$name' updated."
}

