# kali-sandbox

A disposable headless Kali Linux sandbox. One image, one shell,
same commands on Windows, macOS and Linux.

## What you get

- Kali Linux, headless, with the command line tools: nmap,
  Metasploit, sqlmap, Hydra, and the rest, plus nano and vim
- No desktop and no GUI apps. Burp and BloodHound CE are not
  included, they need a desktop.
- Terminal inside the box
- USB on by default, no host folder mounted by default
- GPU access with `--gpu` when the host has an NVIDIA GPU,
  so hashcat can use it. Needs the NVIDIA Container Toolkit
  on the host. Without it, the box starts normally with no GPU.
- Non-root user `kali`, with sudo

## Requirements

Install Docker first, then start it:

- Windows or macOS: Docker Desktop
- Linux: Docker Engine

## Quick start

```sh
./manage.sh --shared
```

Windows PowerShell:

```powershell
.\manage.ps1 -Shared
```

That opens a shell in the box. The box stays running after
you exit the shell. Run `./manage.sh stop` to remove it.
Run `./manage.sh` with no arguments to see help.

## Commands

```sh
./manage.sh [--shared] [--fresh] [--gpu] [--memory 4g] [--cpus 4]
./manage.sh stop
./manage.sh reset
./manage.sh purge
```

Windows uses the same flags, PowerShell style:
`.\manage.ps1 -Shared -Fresh -Gpu -Memory 4g -Cpus 4`,
`.\manage.ps1 stop`, `.\manage.ps1 reset`, `.\manage.ps1 purge`.

- No command needed when you pass flags: `./manage.sh --shared`
  opens a shell in the box, starting it first if needed.
  With no arguments, `./manage.sh` prints help. `cli` means
  the same as passing flags and is accepted too.
- `stop`: stop it, keep the image and saved home.
- `reset`: delete the container, image and saved home. Asks first.
- `purge`: full clean up. Does everything `reset` does, plus
  deletes the downloaded Kali base image, so the next build
  downloads it again. Asks first. Files in `./shared` are
  untouched. To reclaim even more Docker disk, run
  `docker system prune -a --volumes`, but note that removes
  all unused Docker images and volumes, not just the sandbox.
- `--shared`: mount `./shared` at `/home/kali/shared` inside Kali.
- Home is saved by default in a Docker volume, so it is
  always the same box, files survive stop and start.
  Use `reset` to wipe it.
- `--fresh`: use-then-burn box instead. Home is not saved,
  files are gone after you exit the shell. Saved home is untouched,
  the next plain run brings it back.
- `--gpu`: give the box access to the host NVIDIA GPU, so
  hashcat can use it. Needs the NVIDIA Container Toolkit on
  the host. Only use it on a machine that has it, otherwise
  Docker fails to start the box. Turning it on or off
  recreates the container, home in the saved volume is kept.
- `--memory 4g` / `--cpus 4`: default is 4g of memory and
  4 CPUs. Pass different values to change them. Use 0 for
  no limit, on a fresh box, run `stop` first if changing
  an existing box. Docker Desktop's Resources cap on
  Windows and macOS still applies on top.

The box never starts on its own. There is no restart policy,
so after a reboot it stays stopped until you run it again.

The first build downloads a few GB and takes a few minutes.
Later starts are fast, the image is already there.

The script rebuilds the image on every start, but Docker
caches every unchanged layer, so later starts are fast and
download nothing when nothing changed. If the `Dockerfile`
changed, the image is rebuilt and the container is recreated,
with home in the saved volume kept. Only a changed base image
or a changed install step downloads again. If you run
`apt update` inside the box, that downloads updates for that
session only, and they are gone after `stop` unless the tool
is added to the `Dockerfile`.

## Resources

By default the box gets 4g of memory and 4 CPUs. To set
different values:

```sh
./manage.sh --memory 8g --cpus 8
```

Memory and CPU are container settings, not image settings.
To change them later, run it again with new values. The
saved container is reused, the limits are updated live, and
there is no rebuild and no file loss. One limit on live
updates: raising memory to more than double the original
limit needs a `stop` first.

Mounts are different: adding `--shared` later needs a
recreate, and home in the saved volume is kept. Mounts stay
with the box once added. To remove one, run `stop`, then
run again without it.

On Windows and macOS, Docker Desktop also has its own cap in
Settings, Resources. The sandbox cannot use more than that,
so raise it there first if needed. On Linux there is no
separate cap, the host limit applies.

## USB

USB is on by default. On a Linux host, USB devices plugged in
before starting appear inside the box. On Windows and macOS,
Docker Desktop does not pass host USB through, so the box
starts the same but sees no host USB devices.

## Files

- `Dockerfile`: the image.
- `.dockerignore`: keeps the build context to the files the image needs.
- `manage.sh`: the script for macOS and Linux, also Git Bash / WSL.
- `manage.ps1`: the same commands for Windows PowerShell.
- `shared/`: the only host folder ever shared, and only with `--shared`.

## Notes

Use it only for practice on systems you own or are allowed to
test. The image has Kali's headless tools. Install anything
else inside the box for one session with `apt`, or add it
to the `Dockerfile`, then run it again to rebuild. Home is kept.

There is no password in setup, and no password on the
command line, so nothing leaks into shell history. To set
a password for the `kali` user, open a shell in the box
and run `passwd`. It prompts interactively, so the
password never goes into history.

## Troubleshooting

If the box will not start, run these two commands. The first
shows whether the container is running or exited. The second
shows why it stopped:

```sh
docker ps -a
docker logs kali-sandbox
```
