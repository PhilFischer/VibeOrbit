#!/usr/bin/env bash
set -e

usage() {
    echo "Usage: orbit <command> [-n <container-name>]"
    echo ""
    echo "Commands:"
    echo "  start   Start an existing container or create a new one if none exists"
    echo "          Use --new to force recreation of the container"
    echo "  stop    Stop the running container"
    echo "  remove  Stop and remove the container"
    echo "  attach  Open an AI coding session inside a running container"
    echo "          Extra args are forwarded to the tool (claude/opencode)."
    echo "          Pass --shell to open a bash session instead."
    echo ""
    echo "Options:"
    echo "  -n <name>   Container name (default: orbit-<current-dir-name>)"
    echo ""
    echo "Mode is read from MODE in orbit.conf (default: opencode)."
    echo "Run setup_claude_orbit.sh --mode <mode> to build the required base image."
}

COMMAND="${1:-}"
shift || true

# Parse all flags in any order, collecting unrecognized args for pass-through.
# Known flags: -n <name>, --new (start), --shell (attach), -h/--help.
CONTAINER_NAME=""
FORCE_NEW=0
SHELL_MODE=0
PASSTHROUGH_ARGS=()
while [ $# -gt 0 ]; do
    case "$1" in
        -n)
            CONTAINER_NAME="${2:?'-n requires an argument'}"
            shift 2
            ;;
        --new)
            FORCE_NEW=1
            shift
            ;;
        --shell)
            SHELL_MODE=1
            shift
            ;;
        -h|--help)
            usage; exit 0
            ;;
        --)
            shift
            PASSTHROUGH_ARGS+=("$@")
            break
            ;;
        *)
            PASSTHROUGH_ARGS+=("$1")
            shift
            ;;
    esac
done

[ -z "$CONTAINER_NAME" ] && CONTAINER_NAME="orbit-$(basename "$(pwd)")"

# Read orbit.conf from the project directory if present (./orbit.conf takes
# precedence over ./.orbit/orbit.conf). Sets CUSTOM_DOCKERFILE, ALLOWED_DOMAINS, ORBIT_MODE.
read_orbit_conf() {
    ORBIT_CONF=""
    if [ -f "$(pwd)/orbit.conf" ]; then
        ORBIT_CONF="$(pwd)/orbit.conf"
    elif [ -f "$(pwd)/.orbit/orbit.conf" ]; then
        ORBIT_CONF="$(pwd)/.orbit/orbit.conf"
    fi
    CUSTOM_DOCKERFILE=""
    ALLOWED_DOMAINS=""
    ORBIT_MODE="opencode"
    if [ -n "$ORBIT_CONF" ]; then
        while IFS= read -r line; do
            line="$(echo "$line" | sed 's/#.*//;s/^[[:space:]]*//;s/[[:space:]]*$//')"
            [ -z "$line" ] && continue
            key="$(echo "$line" | cut -d= -f1 | tr -d '[:space:]')"
            value="$(echo "$line" | cut -d= -f2- | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
            case "$key" in
                DOCKERFILE) CUSTOM_DOCKERFILE="$value" ;;
                DOMAINS)    ALLOWED_DOMAINS="$value" ;;
                MODE)       ORBIT_MODE="$value" ;;
            esac
        done < "$ORBIT_CONF"
    fi
}

# Map mode to its base image name and host config mount.
# Sets BASE_IMAGE, HOST_CONFIG_MOUNT (array of -v args), TOOL_CMD.
resolve_mode() {
    case "$ORBIT_MODE" in
        claude)
            BASE_IMAGE="claude-orbit-base"
            HOST_CONFIG_MOUNT=(
                -v "$HOME/.claude-orbit:/home/node/.claude"
                -v "$HOME/.claude-orbit.json:/home/node/.claude.json"
            )
            TOOL_CMD="claude"
            ;;
        opencode)
            BASE_IMAGE="opencode-orbit-base"
            HOST_CONFIG_MOUNT=(
                -v "$HOME/.config/opencode-orbit:/home/node/.config/opencode"
                -v "$HOME/.local/share/opencode-orbit:/home/node/.local/share/opencode"
            )
            TOOL_CMD="opencode"
            ;;
        *)
            echo "Error: unknown MODE '$ORBIT_MODE' in orbit.conf. Valid values: claude, opencode"
            exit 1
            ;;
    esac
}

case "$COMMAND" in
    start)
        read_orbit_conf
        resolve_mode

        # Determine which image to use; validate early
        IMAGE_NAME="$BASE_IMAGE"
        if [ -n "$CUSTOM_DOCKERFILE" ]; then
            DOCKERFILE_PATH="$(pwd)/$CUSTOM_DOCKERFILE"
            if [ ! -f "$DOCKERFILE_PATH" ]; then
                echo "Error: dockerfile '$CUSTOM_DOCKERFILE' from orbit.conf not found."
                exit 1
            fi
            IMAGE_NAME="orbit-$(basename "$(pwd)")-image"
        elif ! docker image inspect "$BASE_IMAGE" >/dev/null 2>&1; then
            echo "Error: Docker image '$BASE_IMAGE' not found."
            echo "Run: ./setup_claude_orbit.sh --mode $ORBIT_MODE"
            exit 1
        fi

        if [ "$FORCE_NEW" = "1" ]; then
            if [ "$(docker ps -q -f "name=^${CONTAINER_NAME}$")" ]; then
                echo "Stopping existing container: $CONTAINER_NAME..."
                docker stop "$CONTAINER_NAME"
            fi
            if [ "$(docker ps -aq -f "name=^${CONTAINER_NAME}$")" ]; then
                echo "Removing existing container: $CONTAINER_NAME..."
                docker rm "$CONTAINER_NAME"
            fi
        fi

        CONTAINER_STARTED=0
        if [ "$(docker ps -q -f "name=^${CONTAINER_NAME}$")" ]; then
            echo "Container '$CONTAINER_NAME' is already running."
        elif [ "$(docker ps -aq -f "name=^${CONTAINER_NAME}$")" ]; then
            echo "Starting existing container '$CONTAINER_NAME'..."
            docker start "$CONTAINER_NAME"
            echo "Container '$CONTAINER_NAME' started."
            CONTAINER_STARTED=1
        else
            if [ -n "$CUSTOM_DOCKERFILE" ]; then
                echo "Building project image '$IMAGE_NAME' from '$CUSTOM_DOCKERFILE'..."
                docker build -t "$IMAGE_NAME" -f "$DOCKERFILE_PATH" "$(pwd)"
                echo "Project image '$IMAGE_NAME' built."
            fi
            echo "Creating container '$CONTAINER_NAME' with $(pwd) -> /workspace (mode: $ORBIT_MODE)..."
            docker run -d \
                --name "$CONTAINER_NAME" \
                --cap-add NET_ADMIN \
                -v "$(pwd):/workspace" \
                "${HOST_CONFIG_MOUNT[@]}" \
                "$IMAGE_NAME"
            echo "Container '$CONTAINER_NAME' created and started."
            CONTAINER_STARTED=1
        fi

        if [ "$CONTAINER_STARTED" = "1" ] && [ -n "$ALLOWED_DOMAINS" ]; then
            echo "Configuring container firewall (allowed: $ALLOWED_DOMAINS)..."
            docker exec -u root "$CONTAINER_NAME" /usr/local/bin/setup_firewall.sh "$ALLOWED_DOMAINS"
        fi
        echo "Run: orbit attach -n $CONTAINER_NAME"
        ;;

    stop)
        if [ "$(docker ps -q -f "name=^${CONTAINER_NAME}$")" ]; then
            echo "Stopping container '$CONTAINER_NAME'..."
            docker stop "$CONTAINER_NAME"
            echo "Container '$CONTAINER_NAME' stopped."
        else
            echo "Container '$CONTAINER_NAME' is not running."
        fi
        ;;

    remove|rm)
        if [ "$(docker ps -q -f "name=^${CONTAINER_NAME}$")" ]; then
            echo "Stopping container '$CONTAINER_NAME'..."
            docker stop "$CONTAINER_NAME"
        fi
        if [ "$(docker ps -aq -f "name=^${CONTAINER_NAME}$")" ]; then
            echo "Removing container '$CONTAINER_NAME'..."
            docker rm "$CONTAINER_NAME"
            echo "Container '$CONTAINER_NAME' removed."
        else
            echo "Container '$CONTAINER_NAME' does not exist."
        fi
        ;;

    attach)
        read_orbit_conf
        resolve_mode
        if ! docker ps -q -f "name=^${CONTAINER_NAME}$" | grep -q .; then
            echo "Error: container '$CONTAINER_NAME' is not running."
            echo "Run: orbit start -n $CONTAINER_NAME"
            exit 1
        fi
        echo "Attaching to '$CONTAINER_NAME' (mode: $ORBIT_MODE)..."
        if [ "$SHELL_MODE" = "1" ]; then
            docker exec -it -w /workspace "$CONTAINER_NAME" /bin/bash "${PASSTHROUGH_ARGS[@]+"${PASSTHROUGH_ARGS[@]}"}"
        else
            docker exec -it -w /workspace "$CONTAINER_NAME" "$TOOL_CMD" "${PASSTHROUGH_ARGS[@]+"${PASSTHROUGH_ARGS[@]}"}"
        fi
        ;;

    help|--help|-h)
        usage
        ;;

    "")
        usage >&2
        exit 1
        ;;

    *)
        echo "Error: unknown command '$COMMAND'" >&2
        usage >&2
        exit 1
        ;;
esac
