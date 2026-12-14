# Running pulse-lab on Windows

The lab is a set of Linux containers driven by bash scripts. On Windows you run it inside **WSL 2** (Windows Subsystem for Linux), a real Linux environment built into Windows 10 and 11, with **Docker Desktop** providing Docker to it. After setup, every command is exactly the same as in the main README.

> **Status:** the lab is tested on macOS (Colima) from a fresh clone: 86/86 verify checks, 44/44 exercises. The Windows path below uses the standard WSL 2 + Docker Desktop setup but has **not yet been tested end to end by us**. If something differs on your machine, please [open an issue](https://github.com/laxman954/pulse-lab/issues/new/choose) with your Windows version and the output of `./lab doctor`.

## 1. Install WSL 2 with Ubuntu (once)
1. Open **PowerShell as Administrator** (Start → type "PowerShell" → right-click → Run as administrator).
2. Run:
   ```
   wsl --install
   ```
   This installs WSL 2 and Ubuntu. Restart Windows when asked.
3. Open **Ubuntu** from the Start menu. The first time, it asks you to create a Linux user name and password (they are separate from your Windows account).
4. Update Ubuntu and install the tools the lab uses:
   ```
   sudo apt update && sudo apt install -y git curl openssl gawk
   ```

Already have WSL? Make sure your distribution uses version 2: in PowerShell, `wsl -l -v` should show `VERSION 2`. If it shows 1: `wsl --set-version Ubuntu 2`. Also run `wsl --update` to get the latest WSL kernel.

## 2. Install Docker Desktop (once)
1. Install [Docker Desktop for Windows](https://docs.docker.com/desktop/setup/install/windows-install/).
2. In Docker Desktop → **Settings → General**: tick **Use the WSL 2 based engine**.
3. **Settings → Resources → WSL integration**: turn on integration for **Ubuntu**. Click **Apply & restart**.
4. Check from the **Ubuntu** terminal:
   ```
   docker version
   docker compose version
   ```
   Both should print versions without errors.

Docker Desktop is free for personal use, education and small businesses; larger companies may need a paid subscription (see Docker's licence terms). Alternative: install Docker Engine directly inside Ubuntu (WSL 2) by following Docker's Linux instructions; the lab works the same way.

## 3. Give WSL enough memory (once)
The lab needs about 4 CPUs and 8 GB of memory. With the WSL 2 engine, Docker's limits come from WSL's settings, not from Docker Desktop.

1. In Windows, open (or create) the file `%UserProfile%\.wslconfig` (for example `C:\Users\YourName\.wslconfig`) in Notepad.
2. Put this in it:
   ```
   [wsl2]
   memory=8GB
   processors=4
   ```
3. In PowerShell: `wsl --shutdown`, then start Docker Desktop and Ubuntu again.

If your PC has 8 GB of RAM in total, use `memory=6GB`: the lab starts, but close other programs while it runs.

## 4. Get the lab: inside Linux, not on C:
In the **Ubuntu** terminal:
```
cd ~
git clone https://github.com/laxman954/pulse-lab.git
cd pulse-lab
```

**Important:**
- Clone **inside the Ubuntu terminal**, into your Linux home folder (`~`). Do **not** clone into `C:\...` or `/mnt/c/...`: files there are slow for containers, and the scripts can lose their "executable" permission.
- Do **not** clone with Git for Windows (Git Bash, GitHub Desktop, Visual Studio). It can convert line endings to Windows style, and the bash scripts then fail with errors like `/usr/bin/env: 'bash\r': No such file or directory`. The repository tells git to keep Linux line endings, but cloning inside Ubuntu avoids the problem completely.
- To open the files in a Windows editor, run `explorer.exe .` from the lab folder, or use VS Code with the **WSL** extension (`code .`).

## 5. Run it
Exactly as in the main README, from the Ubuntu terminal:
```
./lab doctor
./lab up
./lab verify
./lab ex list
```

The tracing UI (Jaeger) opens in your normal Windows browser at http://localhost:16686.

## What `./lab doctor` may say on Windows
| doctor says | What it means | What to do |
|---|---|---|
| `Docker is not reachable` | Ubuntu can't see Docker Desktop | Start Docker Desktop; check **Settings → Resources → WSL integration** is on for Ubuntu |
| `NO  tc netem` | the WSL kernel lacks the delay/loss simulator | `wsl --update` in PowerShell, then `wsl --shutdown` and try again. Without it, only `http-versions-loss` can't run |
| `NO  WireGuard` | the WSL kernel lacks WireGuard | `wsl --update` as above. Without it the VPN to region B can't start, so the VPN checks in `./lab verify` and the BGP/VPN exercises fail |
| `NOTE nf_conntrack_max is host-wide` | normal on Docker Desktop | nothing: the table-full exercise uses another method |

## Common Windows problems
| Symptom | Fix |
|---|---|
| `bash\r: No such file or directory` or `$'\r': command not found` | the files were checked out with Windows line endings: delete the folder and clone again **inside the Ubuntu terminal** (step 4) |
| `Permission denied` when running `./lab` | the clone is on `C:`; clone again into `~` (step 4) |
| `./lab up` is very slow or runs out of memory | check `.wslconfig` (step 3); close other programs |
| Everything stops after Windows sleeps or restarts | start Docker Desktop, then run `./lab up` again (it is safe to repeat) |

## Removing it
In Ubuntu: `./lab reset` and the image removal command from the README's Teardown section. To remove WSL's Ubuntu completely (this deletes everything inside it): `wsl --unregister Ubuntu` in PowerShell.
