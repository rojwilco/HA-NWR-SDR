# Running the radio publisher in Docker

The Docker image runs the same parser as the native install: `rtl_fm`, `multimon-ng`, `ffmpeg`, MQTT publishing and the MP3 stream. Use it on any Linux host with Docker, including other distributions, NAS boxes and existing Docker hosts. `install.sh` and `nwrctl` are not needed.

The image runs as an unprivileged `nwr` user (uid 1000) and is published for `linux/amd64`, `linux/arm64` and `linux/arm/v7`.

## 1. Prepare the host

**Blacklist the DVB driver on the host.** The kernel's DVB-T driver otherwise claims the RTL-SDR before the container can open it. A container cannot do this for you:

```bash
echo 'blacklist dvb_usb_rtl28xxu' | sudo tee /etc/modprobe.d/blacklist-rtl-sdr.conf
sudo modprobe -r dvb_usb_rtl28xxu 2>/dev/null || true   # or reboot
```

**Let the non-root container user open the dongle.** The compose file passes `/dev/bus/usb` into the container and adds the group that owns the device node. Check which group that is:

```bash
lsusb | grep -i rtl          # e.g. Bus 001 Device 004: ID 0bda:2838 Realtek ...
ls -ln /dev/bus/usb/001/004  # the 4th column is the numeric group
```

If the node is owned by `root` group `0` with mode `0664`, install a udev rule so a regular group owns it:

```bash
echo 'SUBSYSTEM=="usb", ATTRS{idVendor}=="0bda", ATTRS{idProduct}=="2838", GROUP="plugdev", MODE="0664"' \
  | sudo tee /etc/udev/rules.d/20-rtl-sdr.rules
sudo udevadm control --reload-rules && sudo udevadm trigger
```

Debian, Ubuntu and Raspberry Pi OS hosts that have the `rtl-sdr` package installed already ship this rule. Set `USB_GID` to the numeric group (default `46`, `plugdev` on Debian-family hosts). Avoid `privileged: true`.

## 2. Configure

Copy [`docker-compose.yml`](../docker-compose.yml) and create a `.env` file next to it:

```env
MQTT_HOST=homeassistant.local
MQTT_USER=mqtt
MQTT_PASS=change-me
SDR_FREQUENCY=162.550M
FIPS_FILTER=001073
AUDIO_ADVERTISE_HOST=192.168.1.50
# USB_GID=46
# NWR_IMAGE_TAG=latest
```

The parser reads settings in this order. Later sources win:

1. The config file at `NWR_CONFIG` (`/config/config.env` in the image). It uses the same format as [`pi/config.env.example`](../pi/config.env.example).
2. Non-empty environment variables.

Every setting in [`CONFIGURATION.md`](../CONFIGURATION.md) can be given either way. The `/config` directory is a volume (`nwr-config` in the compose file). Settings saved there, including future web UI settings, survive image updates. To use a file, place `config.env` in the volume, or uncomment `env_file:` in the compose file. Keep it mode `0640` or stricter because it contains the MQTT password.

### Advertised stream URL

The parser publishes the MP3 stream URL on `nwr/audio/url`. On a native install it detects the host's LAN address. Inside a container it would only find the container's private address, so set one of:

- `AUDIO_ADVERTISE_HOST`: the host's LAN name or IP. The URL becomes `http://<host>:<AUDIO_STREAM_PORT>/nwr.mp3`.
- `AUDIO_STREAM_URL`: a complete URL, for example behind a reverse proxy.

`AUDIO_STREAM_PORT` (default `8765`) is both the port the stream listens on and the host port the compose file publishes. Alternatively, use `network_mode: host` instead of `ports:`. The stream has no authentication, so keep it on a trusted LAN.

## 3. Run

```bash
docker compose up -d
docker compose logs -f nwr
docker compose ps            # shows healthy / unhealthy
```

Use these instead of `nwrctl`: `docker compose restart nwr`, `docker compose pull && docker compose up -d` to update, and `docker compose down` to stop.

The startup log shows which build is running:

```text
Build: version=edge commit=3f2c1a9... built=2026-12-06T23:10:00.000Z
```

### Healthcheck

While the radio pipeline is running, the parser touches a heartbeat file (`NWR_HEARTBEAT_FILE`, `/tmp/nwr-heartbeat` in the image) every few seconds. The container healthcheck marks it **unhealthy** when the file is more than 30 seconds old. That happens when the pipeline keeps failing, for example with no dongle, the dongle claimed by the DVB driver, or a USB permission error. The parser exits, and Docker restarts it, if the MQTT broker is unreachable at startup.

## Image tags

Images are published to `ghcr.io/rojwilco/ha-nwr-sdr`. Forks publish to `ghcr.io/<their-owner>/ha-nwr-sdr`; set `NWR_IMAGE_OWNER` in `.env`.

| Tag | Built from | Use |
|---|---|---|
| `latest`, `X.Y`, `X.Y.Z` | release tags `vX.Y.Z` | normal installs; pin `X.Y.Z` for reproducibility |
| `edge` | every push to the default branch | latest development build |
| `branch-<name>` | pushes or manual runs on other branches (`/` becomes `-`) | test a feature branch on real hardware |
| `sha-<short sha>` | every development build | pin an exact commit |

```bash
docker pull ghcr.io/rojwilco/ha-nwr-sdr:latest
docker pull ghcr.io/rojwilco/ha-nwr-sdr:4.1.0
docker pull ghcr.io/rojwilco/ha-nwr-sdr:edge
docker pull ghcr.io/rojwilco/ha-nwr-sdr:branch-my-feature
docker pull ghcr.io/rojwilco/ha-nwr-sdr:sha-3f2c1a9
```

With compose, set `NWR_IMAGE_TAG=edge` (or any tag above) in `.env`, then run `docker compose pull && docker compose up -d`.

Release and `edge` images cover all three architectures. `branch-*` and `sha-*` images from other branches are built for amd64 and arm64 only. `sha-*` and `branch-*` images older than 30 days are deleted automatically.

## Build locally

To test changes that have not been pushed, run this from a checkout:

```bash
docker compose build            # tags the image with NWR_IMAGE_TAG
docker compose up -d
# or
docker build -t ha-nwr-sdr:local --build-arg NWR_BUILD_SHA=$(git rev-parse HEAD) .
```

## Maintainers: publishing setup

- The **Docker image** workflow (`.github/workflows/docker.yml`) uses the built-in `GITHUB_TOKEN`; no personal token is needed. It runs the Validate checks first and pushes only if they pass. Pull requests build the image without pushing.
- The package is linked to this repository (through the `org.opencontainers.image.source` label) and by default inherits its visibility and access ("Inherit access from source repository" in the package settings). A public repository therefore gets a public package, and the workflows' `GITHUB_TOKEN` gets access through the repository, so no extra setup is needed.
- If inheritance is turned off, set visibility under **Package settings → Danger Zone**, and grant this repository access (Admin, so cleanup can delete versions) under **Manage Actions access**, which only appears in that case.
- The **Docker image cleanup** workflow runs weekly. Run it manually with *dry-run* checked to see what it would delete. If a real run fails with a permission error when deleting, store a classic personal access token with `read:packages` and `delete:packages` as a repository secret and pass it as the action's `token`.
