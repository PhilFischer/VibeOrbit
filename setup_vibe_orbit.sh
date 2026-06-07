#!/bin/bash

# Exit immediately if a command exits with a non-zero status.
set -e

INSTALL_DIR="$HOME/.local/bin"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Parse --mode flag (default: opencode)
ORBIT_MODE="opencode"
while [ $# -gt 0 ]; do
    case "$1" in
        --mode)
            ORBIT_MODE="${2:?'--mode requires an argument: claude or opencode'}"
            shift 2
            ;;
        *)
            echo "Error: unknown argument '$1'"
            echo "Usage: $0 [--mode claude|opencode]"
            exit 1
            ;;
    esac
done

case "$ORBIT_MODE" in
    claude)   IMAGE_NAME="claude-orbit-base"; DOCKERFILE="docker/Dockerfile.claudecode" ;;
    opencode) IMAGE_NAME="opencode-orbit-base"; DOCKERFILE="docker/Dockerfile.opencode" ;;
    *)
        echo "Error: unknown mode '$ORBIT_MODE'. Valid values: claude, opencode"
        exit 1
        ;;
esac

echo "=== Vibe Orbit Setup (mode: ${ORBIT_MODE}) ==="
echo ""

# 1. Build the Docker image (paths relative to SCRIPT_DIR so setup can be run from anywhere)
echo "Building Docker image: ${IMAGE_NAME} from ${DOCKERFILE}..."
if ! docker build -t "${IMAGE_NAME}" -f "${SCRIPT_DIR}/${DOCKERFILE}" "${SCRIPT_DIR}"; then
    echo "Error: Failed to build Docker image."
    exit 1
fi
echo "Docker image built successfully."
echo ""

# 2. Create mode-specific host config directory and seed from existing host config if available
if [ "$ORBIT_MODE" = "claude" ]; then
    ORBIT_CONFIG_DIR="$HOME/.claude-orbit"
    if [ ! -d "$ORBIT_CONFIG_DIR" ]; then
        echo "Creating Claude orbit config directory: ${ORBIT_CONFIG_DIR}..."
        mkdir -p "$ORBIT_CONFIG_DIR"
        echo "Claude orbit config directory created."
    fi

    # Persist ~/.claude.json across container recreations; seed from host auth if available.
    CLAUDE_ORBIT_JSON="$HOME/.claude-orbit.json"
    if [ ! -f "$CLAUDE_ORBIT_JSON" ]; then
        if [ -f "$HOME/.claude.json" ]; then
            cp "$HOME/.claude.json" "$CLAUDE_ORBIT_JSON"
            echo "Seeded ${CLAUDE_ORBIT_JSON} from ~/.claude.json (existing auth carried over)."
        else
            touch "$CLAUDE_ORBIT_JSON"
        fi
    fi
else
    # OpenCode config dir is bind-mounted into the container but intentionally
    # NOT seeded from the host config. The container's own opencode config
    # (under /home/node/.config/opencode) is authoritative, so we don't copy
    # host-side agents/skills/plugins/etc. into the orbit config dir.
    ORBIT_CONFIG_DIR="$HOME/.config/opencode-orbit"
    if [ ! -d "$ORBIT_CONFIG_DIR" ]; then
        echo "Creating OpenCode orbit config directory: ${ORBIT_CONFIG_DIR}..."
        mkdir -p "$ORBIT_CONFIG_DIR"
        echo "OpenCode orbit config directory created."
    fi

    # OpenCode data dir is bind-mounted into the container. Only auth.json is
    # seeded from the host; the session database (opencode.db*) and other
    # state (storage, snapshots, logs, etc.) are intentionally NOT copied
    # across so each container starts with a fresh session.
    ORBIT_DATA_DIR="$HOME/.local/share/opencode-orbit"
    if [ ! -d "$ORBIT_DATA_DIR" ]; then
        echo "Creating OpenCode orbit data directory: ${ORBIT_DATA_DIR}..."
        mkdir -p "$ORBIT_DATA_DIR"
        echo "OpenCode orbit data directory created."
    fi

    HOST_OPENCODE_DATA="$HOME/.local/share/opencode"
    HOST_OPENCODE_AUTH="$HOST_OPENCODE_DATA/auth.json"
    if [ -f "$HOST_OPENCODE_AUTH" ] && [ ! -f "$ORBIT_DATA_DIR/auth.json" ]; then
        cp "$HOST_OPENCODE_AUTH" "$ORBIT_DATA_DIR/auth.json"
        echo "Seeded $ORBIT_DATA_DIR/auth.json from $HOST_OPENCODE_AUTH (existing auth carried over)."
    fi
fi

# 3. Create installation directory if it doesn't exist
if [ ! -d "$INSTALL_DIR" ]; then
    echo "Creating installation directory: ${INSTALL_DIR}..."
    mkdir -p "$INSTALL_DIR"
fi

# 4. Install unified orbit script
echo "Installing orbit to ${INSTALL_DIR}"
if [ ! -f "$SCRIPT_DIR/orbit.sh" ]; then
    echo "Error: orbit.sh not found in ${SCRIPT_DIR}"
    exit 1
fi
cp "$SCRIPT_DIR/orbit.sh" "$INSTALL_DIR/orbit"
chmod +x "$INSTALL_DIR/orbit"
echo "orbit installed."
echo ""

# 5. Check if INSTALL_DIR is in PATH
if [[ ":$PATH:" != *":$INSTALL_DIR:"* ]]; then
    echo "Warning: ${INSTALL_DIR} is not in your PATH."
    echo ""
    echo "To use orbit from anywhere, add this line to your shell configuration:"
    echo ""
    if [ -n "$BASH_VERSION" ]; then
        echo "  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.bashrc"
        echo "  source ~/.bashrc"
    elif [ -n "$ZSH_VERSION" ]; then
        echo "  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc"
        echo "  source ~/.zshrc"
    else
        echo "  export PATH=\"\$HOME/.local/bin:\$PATH\""
    fi
    echo ""
fi

echo "=== Setup Complete (mode: ${ORBIT_MODE}) ==="
echo ""
echo "Usage:"
echo "  1. Navigate to your working directory"
echo "  2. Add MODE = ${ORBIT_MODE} to orbit.conf (or omit to default to opencode)"
echo "  3. Run: orbit start"
echo "  4. Run: orbit attach  (launches ${ORBIT_MODE} inside the container)"
echo ""
if [ "$ORBIT_MODE" = "opencode" ]; then
    echo "To use Vibe Orbit with Claude Code instead: ./setup_claude_orbit.sh --mode claude"
else
    echo "To use Vibe Orbit with OpenCode instead: ./setup_claude_orbit.sh --mode opencode"
fi
echo ""
echo "The working directory will be mounted at /workspace in the container."
