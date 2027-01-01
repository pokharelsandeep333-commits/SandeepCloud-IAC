# server/hermes/

[Hermes Agent](https://github.com/NousResearch/hermes-agent) v1.1.2 on the Wazuh server, as its own user. It reads the Wazuh alerts, explains them on Telegram, and helps fix things when its owner says so.

It's a script and not Terraform: Terraform builds the machine here, and the live server ignores changes to its first-boot script on purpose.

## 📁 Files

| File | On the server | Does |
|---|---|---|
| `install.sh` | by hand, once | The `hermes` user, Hermes at a pinned commit, its settings and its boot service |
| `signin.sh` | `/usr/local/sbin/hermes-signin` | Asks for the Telegram bot, the web app password and the AI model, then makes the alert job and publishes the web app on the tailnet |
| `wazuh-alerts.py` | `/usr/local/sbin/hermes-wazuh-alerts` | Collects new alerts of level 7 and up, and the day's counts |
| `prompts/` | `/usr/local/share/hermes-wazuh` | What the alert job asks the model |
| `agent-rules.md` | `/home/hermes/soc/AGENTS.md` | Hermes's own rules and where things are |

## 🔔 How an alert gets to the phone

Every 5 minutes the reader looks at Wazuh's alert file for alerts of level 7 and up, and three things Wazuh rates lower: an SSH login from outside the tailnet, a user's first sudo, and an agent that stopped reporting (told once, after about 20 minutes). With nothing new, the model isn't called. Otherwise the alerts go to the model, grouped by rule and agent. It writes to Telegram only when something needs the owner, and stays silent about blocked scans, benchmark results and updates. The same rule on the same agent comes once an hour, except level 12 and up. Discord still gets level 10 and up straight from Wazuh, so a mistake by the model can't hide those. There is no daily summary. Tailscale SSH logins aren't in there, because they don't go through `sshd`, and Windows logons don't carry an address.

## 🎙️ Voice

Send the bot a voice message and it can answer with one. Whisper (`base`, English) turns speech into text and Piper speaks, both on this server, so no extra speech service gets the audio. Telegram still carries the messages, and the text goes to the AI model like a typed one. The alert job can't speak: its tools stay off.

## 🧰 What the chat can do besides

`install.sh` sets these up too. None needs another paid account, and the alert job can use none of them.

| Tool | Comes from |
|---|---|
| Making images | The same ChatGPT subscription as the model |
| Reading web pages | Exa's free tier, no key. The addresses it reads go to Exa |
| A browser | Chromium on this server |
| PDF, Word, Excel and PowerPoint files | Python libraries on this server, in their own environment |

## 🔒 Full sudo, on purpose

Hermes may run anything as root. Alerts hold text that attackers write, and a model can be tricked by text, so **whoever tricks Hermes controls this server**. That risk is accepted. What limits it:

- The job that reads the alerts has **no tools that touch the server**. It can only write a message.
- Telegram answers one user ID. The web app is on the tailnet only and asks for a login.
- Commands on Hermes's danger list go to a model that approves, refuses or asks in the chat (`approvals.mode: smart`, the owner's choice; `manual` always asks). That list is a safety net, not a wall: a plain `sudo` command isn't on it.
- The tailnet policy lets this server reach almost nothing else, so a takeover stays here.

## 🛠️ Everyday

```bash
sudo -iu hermes                           # become Hermes's user; `hermes` opens a chat
sudo systemctl status hermes-gateway
sudo journalctl -u hermes-gateway -n 50
sudo -iu hermes hermes cron list          # the alert job
sudo -iu hermes hermes update             # a newer release
sudo hermes-signin                        # change the bot, the password or the model
```

- **Stop it:** `sudo systemctl disable --now hermes-gateway`.
- **Take its sudo away:** `sudo rm /etc/sudoers.d/hermes`. The alert job needs sudo too, so it stops working.
- **Change the voice:** `sudo -iu hermes hermes config set tts.piper.voice <name>`, then `sudo systemctl restart hermes-gateway`. Hermes can't restart its own gateway.
- **Backup:** settings, memory, skills and jobs go to R2 every day with this server's backup. The chats are left out on purpose. The logins are too: type them again with `hermes-signin`.
