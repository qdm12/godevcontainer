# Development container

Development container that can be used with VSCode.

It works on Linux, Windows (WSL2) and OSX.

## Requirements

- [VS code](https://code.visualstudio.com/download) installed
- [VS code dev containers extension](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers) installed
- [Docker](https://www.docker.com) **or** [Podman](https://podman.io) installed and running

## Where the configuration lives

A part of the configuration of this dev container is baked into the container image, as the [`devcontainer.metadata` label](https://containers.dev/implementors/spec/#image-metadata):

| Label key | Value |
| --- | --- |
| `postCreateCommand` | [`~/.ssh.sh`](https://github.com/qdm12/basedevcontainer/blob/master/.ssh.sh) |
| `postStartCommand` | `gh-token render && link-agent-skills`, see the [`gh`](#gh) section and [Agent context](#agent-context) |
| `containerEnv` | `TZ`, read from the host variable of the same name, and `SSH_AUTH_SOCK=/tmp/ssh-agent.sock` |
| `customizations.vscode` | the VSCode extensions and settings, the Go ones (gopls, gofumpt, golangci-lint, test flags) included |

What are left in `devcontainer.json` ([docker](docker/devcontainer.json) or [podman](podman/devcontainer.json)) are:

- what the Dockerfile label cannot carry: `name`, `build`, `runArgs`, `workspaceFolder`
- the volume mounts, to ease modifications and be easily commented if needed
- for [podman](podman/devcontainer.json) only, `CONTAINER_HOST` and `DOCKER_BUILDKIT`: the image cannot know which engine you drive.

Your `devcontainer.json` is applied after the label and merges information differently:

- `containerEnv` overrides key by key, not the entire dev container label-defined environment variables
- `postCreateCommand` is **not** replaced. The image built-in `~/.ssh.sh` runs first and yours (`go mod download && go mod tidy`) after.
- `postStartCommand` is **not** replaced either: the image's `gh-token render && link-agent-skills` runs first, then yours. Chaining runs the other way too - a `postCreateCommand` that fails skips `postStartCommand` entirely, and `gh` then reports not logged in.
- `customizations.vscode.extensions` are added to the image pre-defined extensions. To drop a pre-defined extension, prefix its id with `-`, for example `"-ms-azuretools.vscode-docker"`.
- `customizations.vscode.settings` are defaults for the container, and can be overridden key by key.

## Setup

1. This dev container expects to bind mount several files directly, so they must exist on the host, even if empty:

    ```sh
    touch ~/.gitconfig # git configuration
    touch ~/.zsh_history # ZSH shell commands history
    touch ~/AGENTS.md # AI agent context file
    touch ~/.config/containers/auth.json # Container registry credentials for container engine
    mkdir -p ~/.config/devcontainer # GitHub tokens, one sub-directory per project (see the gh section)
    ```

   On top of these files, note by default this container bind mounts:

    - Some public files from `~/.ssh` (no private key), see the [SSH agent section below](#ssh-agent)
    - The Docker daemon socket `/var/run/docker.sock` (for [./docker](./docker)) or the Podman socket `${XDG_RUNTIME_DIR}/podman/podman.sock` (for [./podman](./podman))

   You can alternatively modify the mounts in `devcontainer.json` to suit your needs.
1. The container runs as an unprivileged user with uid `1000` and gid `1000` by default. Any bind mounts from the host should therefore be writable and/or readable by that group id and/or user id, including your workspace. A quick way to do so is with the following shell commands on the host, from the workspace:

    ```sh
    # Workspace - group read/write
    chown -R :1000 .
    chmod g+rw -R .
    # Config files - group read/write
    chown :1000 ~/.gitconfig ~/.zsh_history ~/AGENTS.md ~/.config/containers/auth.json ~/.ssh/known_hosts
    chmod g+rw ~/.gitconfig ~/.zsh_history ~/AGENTS.md ~/.config/containers/auth.json ~/.ssh/known_hosts
    # SSH public files - group read
    chown :1000 ~/.ssh/*.pub ~/.ssh/allowed_signers
    chmod g+r ~/.ssh/*.pub ~/.ssh/allowed_signers
    ```

1. **For OSX hosts**: ensure the project directory and your home directory `~` are accessible by the container engine.
1. Whether you want to use SSH or not, see the [SSH keys section below](#ssh-keys)
1. Open the command palette in Visual Studio Code (CTRL+SHIFT+P).
1. Select `Dev-Containers: Open Folder in Container...` and choose the project directory.

### Agent context

`~/AGENTS.md` is mounted at `/AGENTS.md`, at the root of the container filesystem, read-only. AI coding agents look for an `AGENTS.md` file in their working directory and in each of its parent directories, so a single file at `/` applies to every checkout, whatever `localWorkspaceFolder` the dev container was opened with, and to any harness following that convention. Edit it on the host.

The base image installs [skills/gh-tokens](https://github.com/qdm12/basedevcontainer/tree/master/skills/gh-tokens) at `~/.agents/skills/gh-tokens/`, the directory the [Agent Skills](https://github.com/agentskills/agentskills) convention has agents search: Pi, Codex and OpenCode look there. Claude Code looks in `~/.claude/skills` instead, so `link-agent-skills` - the second half of the image's `postStartCommand` - links every skill of `~/.agents/skills` into the directories those agents search on their own. One file, found wherever an agent looks, and nothing to keep in sync. Note this installation does not override if there is already such a skill.

### SSH keys

Three options as subsections below: ssh agent, ssh bind mount, or no ssh.

#### SSH agent

This is the default, preferred and more secure method.
You need to have the agent running on your host and have the environment variable `SSH_AUTH_SOCK` set to the path to the agent socket.

Just make sure you have the `~/.ssh/known_hosts` file on your host.

For example, if your SSH private key is `~/.ssh/id_ed25519` you can have a systemd unit `~/.config/systemd/user/ssh-agent.service` like this:

```ini
[Unit]
Description=OpenSSH key agent
Documentation=man:ssh-agent(1)
Wants=network-online.target
After=network-online.target

[Service]
Type=simple
Environment=SSH_AUTH_SOCK=%t/ssh-agent.sock
ExecStart=/usr/bin/ssh-agent -D -a %t/ssh-agent.sock
# Leading - so a missing/unreadable key never fails the unit.
# Loops because the socket is created shortly after ssh-agent starts.
ExecStartPost=-/bin/sh -c 'for i in $(seq 1 50); do ssh-add %h/.ssh/id_ed25519 2>/dev/null && exit 0; sleep 0.1; done; exit 1'
Restart=on-failure
RestartSec=1s
UMask=0077

[Install]
WantedBy=default.target
```

💁 this also works on WSL2 with Ubuntu

By default, the devcontainer mounts files to be able to use GPG SSH git commit signing with an `signingkey`-named key:

- `~/.ssh/allowed_signers` <-> `/home/user/.ssh/allowed_signers`
- `~/.ssh/signingkey.pub` <-> `/home/user/.ssh/signingkey.pub` - `signingkey.pub` may need to be adapted to match your key filename

If you do not want to use GPG SSH git commit signing, comment out the mounts in `devcontainer.json`:

```jsonc
{
    "source": "${localEnv:HOME}/.ssh/signingkey.pub",
    "target": "/home/user/.ssh/signingkey.pub",
    "type": "bind,readonly"
},
{
    "source": "${localEnv:HOME}/.ssh/allowed_signers",
    "target": "/home/user/.ssh/allowed_signers",
    "type": "bind,readonly"
},
```

#### SSH bind mount

You bind mount `~/.ssh` to `/mnt/ssh` in the container, and the [ssh script](https://github.com/qdm12/basedevcontainer/blob/master/.ssh.sh) takes care of mapping those to `~/.ssh` in the container depending on the host platform.

This is **not the default** so `devcontainer.json` needs the following changes:

1. Comment out with `//`

    ```jsonc
    {
        "source": "${localEnv:SSH_AUTH_SOCK}",
        "target": "/tmp/ssh-agent.sock",
        "type": "bind"
    },
    {
        "source": "${localEnv:HOME}/.ssh/signingkey.pub",
        "target": "/home/user/.ssh/signingkey.pub",
        "type": "bind,readonly"
    },
    {
        "source": "${localEnv:HOME}/.ssh/allowed_signers",
        "target": "/home/user/.ssh/allowed_signers",
        "type": "bind,readonly"
    },
    ```

1. Uncomment by removing `//`:

    ```jsonc
    // {
    //     "source": "${localEnv:HOME}/.ssh",
    //     "target": "/mnt/ssh",
    //     "type": "bind"
    // },
    ```

1. Clear `SSH_AUTH_SOCK` using:

    ```jsonc
    "containerEnv": {
        "SSH_AUTH_SOCK": ""
    },
    ```

   as well as, for integrated terminals:

   ```jsonc
   "customizations": {"vscode": {"settings": {"terminal.integrated.env.linux": {"SSH_AUTH_SOCK": ""}}}},
   ```

#### No SSH

If you do not want to use SSH at all, comment out all the ssh mounts in `devcontainer.json`:

```jsonc
{
    "source": "${localEnv:SSH_AUTH_SOCK}",
    "target": "/tmp/ssh-agent.sock",
    "type": "bind"
},
{
    "source": "${localEnv:HOME}/.ssh/known_hosts",
    "target": "/etc/ssh/ssh_known_hosts",
    "type": "bind"
},
{
    "source": "${localEnv:HOME}/.ssh/signingkey.pub",
    "target": "/home/user/.ssh/signingkey.pub",
    "type": "bind,readonly"
},
{
    "source": "${localEnv:HOME}/.ssh/allowed_signers",
    "target": "/home/user/.ssh/allowed_signers",
    "type": "bind,readonly"
},
```

1. Clear `SSH_AUTH_SOCK` using:

    ```jsonc
    "containerEnv": {
        "SSH_AUTH_SOCK": ""
    },
    ```

   as well as, for integrated terminals:

   ```jsonc
   "customizations": {"vscode": {"settings": {"terminal.integrated.env.linux": {"SSH_AUTH_SOCK": ""}}}},
   ```

## `gh`

You have multiple ways to handle authentication with `gh`:

- (**preferred**) use [`gh-token`](#gh-token) with a bind mounted config file - tailored for multiple tokens and AI agents
- bind mount `~/.config/gh/hosts.yml` and run `gh auth login` if needed
- inject `GH_TOKEN` via the `devcontainer.json`'s `"containerEnv"` object

### `gh-token`

The base image ships [`gh-token`](https://github.com/qdm12/basedevcontainer/blob/master/bin/gh-token), and the `devcontainer.json` of this repository bind mounts one token file per project, so `gh` works from the moment the container starts and an AI agent can act as several identities without a token ever landing in its environment.

1. [Create a fine grained personal access token](https://github.com/settings/personal-access-tokens) limited to the repositories your project needs.
2. On your host, (temporarily) set `localWorkspaceFolderBasename` to the directory name of your project, for example `localWorkspaceFolderBasename=widgets`, and then run this on the host:

    ```sh
    mkdir -p ~/.config/devcontainer/$localWorkspaceFolderBasename
    touch ~/.config/devcontainer/$localWorkspaceFolderBasename/gh-tokens.ini
    chmod 600 ~/.config/devcontainer/$localWorkspaceFolderBasename/gh-tokens.ini
    $EDITOR ~/.config/devcontainer/$localWorkspaceFolderBasename/gh-tokens.ini
    ```

   Edit the file, with one ini section per token, for example:

    ```ini
    [profile "primary"]
            token = github_pat_11XXXXXXXXXXXXXXXX
            description = acme/widgets: issues and pull requests, read and write

    [profile "docs"]
            token = github_pat_11YYYYYYYYYYYYYYYY
            description = acme-corp/widgets-docs: issues only

    [gh]
            default = primary
    ```

   `default` names the profile plain `gh` uses. It is optional with a single profile and required with several. `description` is read by nobody - it is there so a person, or an AI agent, can pick the right token without trying each of them.
3. Start the container. Its `postStartCommand` runs `gh-token render`, which reads your config file bind mounted from `${localEnv:HOME}/.config/devcontainer/${localWorkspaceFolderBasename}/gh-tokens.ini` to `~/.config/gh-tokens.ini` and writes the default profile to `~/.config/gh/hosts.yml`; `gh auth status` then reports that account. Nothing goes over the network at start and no token lands in the environment.
4. To act as another profile, name it in the command:

    ```sh
    gh-token docs -- gh issue close 42
    ```

   The token is exported to that one command only, so the identity you act as stays in the command line rather than in global state. `gh-token --help` is the whole interface, and [`skills/gh-tokens/SKILL.md`](https://github.com/qdm12/basedevcontainer/blob/master/skills/gh-tokens/SKILL.md) is the same thing for agents.

Editing the file takes effect at the next render - a container restart, or `gh-token render` by hand. If `~/.config/gh/hosts.yml` already held a `github.com` entry from `gh auth login`, it is kept under a `previous:` key in that file and a warning names it.

A file that holds no token is harmless: `gh-token render` says so and leaves `gh` unauthenticated, since a half-filled file must not stop the container from starting. Same when the container cannot read it, which is a question of ownership as the container reads it as uid `1000`. An ambiguous default (several profiles, no `default`) is fatal instead, as picking one would decide which account signs your issues and pull requests.

### `GH_TOKEN`

To inject a single token from the host environment instead, put this in `devcontainer.json`:

```jsonc
"containerEnv": {
    "GH_TOKEN": "${localEnv:GH_TOKEN}"
},
```

Note `gh` prefers `GH_TOKEN` over `~/.config/gh/hosts.yml`, so it shadows `gh-token` for every command of the container: that is why the image does not set it any more.

## Customization

For customizations to take effect, you should "rebuild and reopen":

1. Open the command palette in Visual Studio Code (CTRL+SHIFT+P)
2. Select `Dev-Containers: Rebuild Container`

Customizations available are notably:

- Changes to the container image in [Dockerfile](Dockerfile)
- Changes to VSCode **settings** and **extensions** in `devcontainer.json` (in the `podman/` or `docker/` directory, whichever you use), which complete/override the ones the image ships in its `LABEL`, see [Where the configuration lives](#where-the-configuration-lives).
- Change the entrypoint script by adding a bind mount in `devcontainer.json` of a shell script to `/home/user/.welcome.sh` to replace the [current welcome script](https://github.com/qdm12/godevcontainer/blob/master/shell/.welcome.sh). For example:

    ```jsonc
    // Welcome script
    {
        "source": "/yourpath/.welcome.sh",
        "target": "/home/user/.welcome.sh",
        "type": "bind"
    }
    ```

- Change the container configuration in `devcontainer.json`
- Add other services in a `docker-compose.yml`, see [this README section](https://github.com/qdm12/godevcontainer/blob/master/README.md#docker-composeyml)
- More customizations available are documented in the [devcontainer.json reference](https://containers.dev/implementors/json_reference/).

## Container engine

This container does not run an engine of its own, it mounts the **host's** container engine API socket at the canonical path `/var/run/docker.sock`.
That way `docker`, `docker compose` and `podman-remote` (symlinked as `podman`) drive the host engine (run, build, cross-architecture build) and share its images etc.
Nothing needs to be installed beyond the client CLIs already in the image, and there are no privileges involved.

Because the host socket path differs per engine, there are two configurations, one per engine: `podman` and `docker`.

To ease using the host engine, because volume paths resolve on the host, the checkout is mounted at the same absolute path inside and outside the container (`workspaceFolder`), so `docker run -v $PWD/data:/data` refers to the same files on both sides. Note this is still limited to the bind mounted volumes, mounting a container path that the host does not have will fail.

### Docker engine

See [docker/devcontainer.json](docker/devcontainer.json) for the Docker Desktop or dockerd engine. It mounts the host's `/var/run/docker.sock` at the canonical path inside the container.

It builds and cross-builds using the docker plugin buildx.

A rootful dockerd socket belongs to `root:docker`, so the unprivileged user needs that group to open it. Uncomment the `--group-add` line of the `runArgs` key in [.devcontainer/docker/devcontainer.json](docker/devcontainer.json) and give it the group of the socket, reported by `stat -c %g /var/run/docker.sock`. Nothing is rebuilt: the group is granted when the container is created.

Rather than writing the number into the file, use the `${localEnv:DOCKER_GID}` form of the same line and export the value on the host, which the extension substitutes for you:

```sh
export DOCKER_GID=$(stat -c %g /var/run/docker.sock)
```

An unset variable yields `--group-add=` and the container fails to start, so keep the line commented out when you have no rootful socket to reach.

Baking the group into the image is a separate matter, and only available when you build the image yourself: pass `DOCKER_GID` to [alpine.Dockerfile](../alpine.Dockerfile), as documented in [Non-root user](../README.md#non-root-user). The one-line `Dockerfile` this devcontainer builds declares no `ARG`, so a `DOCKER_GID` entry in its `build.args` is discarded with a `one or more build args were not consumed` warning.

**Docker Desktop / OrbStack / Colima**: their socket is world-writable, nothing to do.

### Podman engine

See [podman/devcontainer.json](podman/devcontainer.json) for the Podman engine.

#### Setup the devcontainer

To create the devcontainer, the extension shells out to the CLI named by VSCode's setting `dev.containers.dockerPath`. Point it at the **`podman` CLI**, as an **absolute path**.

```jsonc
"dev.containers.dockerPath": "/usr/bin/podman",
```

Nothing else needs to point at the engine: `podman` carries its own connection configuration (the rootless socket at `${XDG_RUNTIME_DIR}/podman/podman.sock` by default, or a `podman system connection`), so no socket path or Docker host setting is involved.

⚠️ Podman must log events to a **file**, set once on the host in `~/.config/containers/containers.conf`:

```toml
[engine]
events_logger = "file"
```

Right after `podman run`, the Dev Containers CLI waits for the container `start` event on a `podman events --filter event=start` stream it started a millisecond earlier. The `podman` CLI has to initialize its database before it subscribes, so the event lands first - and the journald logger, rootless Podman's default, keeps no replayable log to recover it from, so the window hangs forever at `Container started`. A file-backed log is replayable, so the event is never lost. References: [devcontainers/cli#1236](https://github.com/devcontainers/cli/issues/1236), [microsoft/vscode-remote-release#7980](https://github.com/microsoft/vscode-remote-release/issues/7980).

💁 Why the `podman` CLI and not a Docker CLI against Podman's API: `--userns=keep-id` in [devcontainer.json](podman/devcontainer.json) `runArgs` is a Podman user namespace mode. A Docker CLI has `--userns` too, but validates its value client-side and rejects everything but `host` (`docker: --userns: invalid USER mode`), so `keep-id` never reaches Podman - and Podman's Docker-compatible API ignores `UsernsMode` altogether, so even `--userns=host` through that API is a no-op. Without the user namespace mapping, the container's uid 1000 is the host's `subuid+999`: files written in the bind-mounted workspace land outside your uid, and the bind-mounted Podman socket (mode `0660`, your user only) is unreachable from inside.

#### Host engine access

It mounts the host's `${XDG_RUNTIME_DIR}/podman/podman.sock` at the canonical `/var/run/docker.sock` inside the container. If your editor server does not export the environment variable `XDG_RUNTIME_DIR`, hardcode it in the [devcontainer.json](podman/devcontainer.json) mounts to the value given by running `echo "/run/user/$(id -u)"`. That way all `docker`, `docker compose` (default docker socket path) and `podman` (using `CONTAINER_HOST`) all work using the same socket path.

The Docker buildx plugin is not supported by a Podman host, so `DOCKER_BUILDKIT=0` is set. Cross building is still possible.
