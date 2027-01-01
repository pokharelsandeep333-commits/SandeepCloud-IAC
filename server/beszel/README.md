# server/beszel/

The [Beszel](https://beszel.dev/) resource agent: CPU, memory, disk, network and container graphs of each server, on the hub in the homelab laptop's WSL. Same files for SandeepCloud, the Ad-Blocker and the Wazuh server.

```bash
sudo bash server/beszel/install.sh    # on the server, from the repo clone, once it's on the tailnet
```

`restore.sh` runs it on a rebuilt server. It's safe to run again, also for an upgrade, and it restarts only the agent and its gateway.

**A new server:** in the dashboard, **Add System** with its name, its Tailscale IP and port 45876. The form's token isn't used. **A rebuilt server:** edit the Host/IP of the existing system, so its history stays.

| File | On the server at | What it is |
|---|---|---|
| `install.sh` | not copied | Downloads the pinned agent, checks its SHA-256, installs the files below |
| `hub-key.pub` | `/etc/beszel-agent/key.pub` | The hub's **public** key. Only the hub, which holds the private half, can read the metrics |
| `beszel-agent.service`, `beszel-agent-start.sh` | systemd, `/usr/local/libexec/beszel-agent-start` | The agent, unprivileged. It looks up the server's Tailscale IP at each start and listens only there, TCP 45876 |
| `beszel-docker-metrics.socket`, `.service`, `metrics_proxy.py` | systemd, `/usr/local/libexec/beszel-docker-metrics.py` | The gateway between the agent and Docker |
| `test_metrics_proxy.py` | not copied | Tests against a fake Docker, on Linux: `python3 -I server/beszel/test_metrics_proxy.py` |

## Why a gateway

Access to Docker's socket is as good as root, and mounting it read-only doesn't change that. So the agent never gets it. The gateway passes on only the container list, one-shot statistics, version, basic host info and ping, and strips commands, mounts, labels and settings from the answers. Everything else gets a 403. The gateway itself does hold the socket, so it has no network access and no other rights.

## Limits

- **Upgrades:** the hub first, then `BESZEL_VERSION` and `BESZEL_SHA256` in `install.sh`, then run it on all three servers. Check that release's `agent/docker.go` for new Docker calls first: the gateway refuses anything it doesn't know. Dependabot doesn't cover this pin.
- **Memory:** about 30 MB for both services. The agent is capped at 128 MB and the gateway at 96 MB, and if the server runs out of memory, the agent is stopped before the apps.
- **Not tested yet:** the step inside a full `restore.sh` run. The installer itself ran on both live servers on 2026-12-23; on SandeepCloud it replaced the first install from 2026-10-29 in place.
