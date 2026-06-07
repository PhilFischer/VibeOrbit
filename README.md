# Vibe Orbit

Run [OpenCode](https://opencode.ai) (or [Claude Code](https://claude.ai/code)) inside a Docker sandbox. Your project directory is mounted into a long-lived container that has the AI coding tool pre-installed. Each project gets its own container; containers survive restarts and reuse their state.

---

## Prerequisites

- Docker
- Bash (macOS/Linux or WSL on Windows)
- An API key for your chosen AI provider (OpenCode supports Anthropic, OpenAI, and others)

---

## Setup (one time)

Clone this repo, then run the setup script from its directory:

```bash
git clone https://github.com/PhilFischer/vibe-orbit
cd vibe-orbit
./setup_vibe_orbit.sh              # OpenCode (default)
./setup_vibe_orbit.sh --mode claude  # Claude Code instead
```

This will:

1. Build the mode-specific Docker base image (`opencode-orbit-base` or `claude-orbit-base`)
2. Create the persistent config directory on the host:
   - OpenCode: `~/.config/opencode-orbit/` — seeded from `~/.config/opencode/` if it exists
   - Claude Code: `~/.claude-orbit/` — seeded from `~/.claude.json` if it exists
3. Install the `orbit` command to `~/.local/bin/orbit`

If `~/.local/bin` is not on your `PATH`, the script will print the exact line to add to your shell config.

To set up a second mode later without affecting the current one, just run setup again with `--mode`:

```bash
./setup_vibe_orbit.sh --mode claude   # adds claude-orbit-base alongside opencode-orbit-base
```

---

## Daily usage

Navigate to any project directory and run:

```bash
orbit start          # create or resume the container for this directory
orbit attach         # launch OpenCode inside the container
```

When you're done:

```bash
orbit stop           # pause the container (keeps state)
orbit remove         # stop and delete the container
```

### All commands

| Command | Description |
|---------|-------------|
| `orbit start` | Start an existing stopped container, or create a new one |
| `orbit start --new` | Force-recreate the container (required after changing `orbit.conf`) |
| `orbit stop` | Stop the running container |
| `orbit remove` | Stop and remove the container |
| `orbit attach` | Open a coding session in the running container |
| `orbit attach --shell` | Open a raw bash session instead |

All commands accept `-n <name>` to override the default container name (`orbit-<dirname>`).

---

## Project configuration (`orbit.conf`)

Place an `orbit.conf` file in your project directory to customize the container for that project. All keys are optional.

`orbit start` looks for the config file in two locations (first match wins):

1. `./orbit.conf`
2. `./.orbit/orbit.conf`

```ini
# orbit.conf

# AI coding tool to use (default: opencode)
MODE = opencode

# Use a project-specific Dockerfile (must start with FROM opencode-orbit-base)
DOCKERFILE = ./Dockerfile.orbit

# Restrict outbound network access to these domains only
DOMAINS = github.com, openrouter.ai, registry.npmjs.org
```

Copy the example template to get started:

```bash
cp /path/to/vibe-orbit/orbit.conf.example ./orbit.conf
```

After editing `orbit.conf`, run `orbit start --new` to apply changes to the container.

### `MODE`

Selects the AI coding tool. Valid values: `opencode` (default), `claude`.

The corresponding base image must exist — run `./setup_vibe_orbit.sh --mode <mode>` to build it. If the image is missing, `orbit start` will tell you exactly what to run.

### `DOCKERFILE`

Points to a Dockerfile relative to `orbit.conf`. The first line must be `FROM <base>` where `<base>` matches the configured mode (`opencode-orbit-base` or `claude-orbit-base`). `orbit start` builds the project image (`orbit-<dirname>-image`) only when creating a new container.

### `DOMAINS`

A comma-separated list of outbound domains the container is allowed to reach. All other outbound traffic is blocked. DNS lookups always work. Because IP addresses are resolved once at container start, IP changes require `orbit start` to refresh the rules.

Leave `DOMAINS` unset for unrestricted network access.

---

## Technical reference

### Directory and mount layout

**OpenCode mode**

| Host path | Container path | Purpose |
|-----------|---------------|---------|
| `$(pwd)` (your project) | `/workspace` | Your project files |
| `~/.config/opencode-orbit/` | `/home/node/.config/opencode` | OpenCode settings, auth, and history |

**Claude Code mode**

| Host path | Container path | Purpose |
|-----------|---------------|---------|
| `$(pwd)` (your project) | `/workspace` | Your project files |
| `~/.claude-orbit/` | `/home/node/.claude` | Claude settings, auth, and history |
| `~/.claude-orbit.json` | `/home/node/.claude.json` | Claude auth token file |

### Image names

| Image | Mode | Built by |
|-------|------|----------|
| `opencode-orbit-base` | opencode | `./setup_vibe_orbit.sh` (default) |
| `claude-orbit-base` | claude | `./setup_vibe_orbit.sh --mode claude` |
| `orbit-<dirname>-image` | either | `orbit start` when `DOCKERFILE` is set |

### Container name

Defaults to `orbit-<dirname>` where `<dirname>` is `basename $(pwd)`. Override with `-n <name>`.

### Network firewall

When `DOMAINS` is set, `orbit start` calls `docker/setup_firewall.sh` inside the container as root after every start. The script:

1. Flushes the iptables `OUTPUT` chain (making the operation idempotent)
2. Allows loopback, established/related connections, and DNS (port 53)
3. Resolves each domain to its current IPv4/IPv6 addresses and adds `ACCEPT` rules
4. Appends a final `DROP` rule to block everything else

Containers are always created with `--cap-add NET_ADMIN` so iptables manipulation is available whether or not a firewall is configured.

### Pre-installed toolchain (inside the container)

| Tool | OpenCode image | Claude Code image |
|------|---------------|-------------------|
| Node.js | 26.x | 26.x |
| `opencode` CLI | latest at build time | — |
| `claude` CLI | — | latest at build time |
| Python 3 + pip | system | system |
| git, curl, iptables | system | system |

### Files in this repo

```
setup_vibe_orbit.sh     # one-time host setup: builds image, installs orbit
orbit.sh                  # the orbit CLI (installed to ~/.local/bin/orbit)
orbit.conf.example        # template for per-project configuration
docker/
  Dockerfile.opencode     # builds opencode-orbit-base (default)
  Dockerfile.claudecode   # builds claude-orbit-base
  entrypoint.sh           # container CMD: marks workspace safe, then sleep infinity
  setup_firewall.sh       # called by orbit start to configure iptables
```

### Rebuilding an image without reinstalling `orbit`

```bash
docker build -t opencode-orbit-base -f docker/Dockerfile.opencode .
docker build -t claude-orbit-base   -f docker/Dockerfile.claudecode .
```
