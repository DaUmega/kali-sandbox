#!/usr/bin/env bash
# kali-sandbox manager for macOS and Linux.
# Windows: use manage.ps1 in PowerShell, or this script in Git Bash / WSL.
# Usage:
#   ./manage.sh [--shared] [--fresh] [--gpu] [--memory 4g] [--cpus 4]
#   ./manage.sh stop
#   ./manage.sh reset
#   ./manage.sh purge
# Default: 4g memory, 4 CPUs. Use 0 for no limit.
set -euo pipefail
cd "$(dirname "$0")"

SHARED=0
FRESH=0
GPU=0
MEMORY="4g"
CPUS="4"

die() { echo "error: $*" >&2; exit 1; }

need_docker() {
  command -v docker >/dev/null 2>&1 || die "Docker not found. Install Docker Desktop from https://www.docker.com/products/docker-desktop/ or Docker Engine on Linux, then start it."
  docker info >/dev/null 2>&1 || die "Docker is installed but not running. Start Docker Desktop, or on Linux run: sudo systemctl start docker"
}

# Build on every start. Docker caches every unchanged layer, so
# this is fast and downloads nothing when nothing changed. But
# it means a changed Dockerfile actually gets built, instead of
# the script silently reusing a stale image.
# If the build makes a new image, the old container was made
# from the old image, so it is removed and recreated. Home in
# the saved volume is kept.
ensure_image() {
  need_docker
  old_id="$(docker image inspect -f '{{.Id}}' kali-sandbox:latest 2>/dev/null || echo "")"
  docker build -t kali-sandbox:latest . || die "docker build failed"
  new_id="$(docker image inspect -f '{{.Id}}' kali-sandbox:latest 2>/dev/null || echo "")"
  if [ -n "$old_id" ] && [ -n "$new_id" ] && [ "$old_id" != "$new_id" ] && container_exists; then
    echo "Image changed, recreating the container. Home in the saved volume is kept."
    docker rm -f kali-sandbox >/dev/null || die "could not remove the old container"
  fi
}

container_running() { [ -n "$(docker ps --filter "name=^kali-sandbox$" --format "{{.Status}}")" ]; }
container_exists() { [ -n "$(docker ps -a --filter "name=^kali-sandbox$" --format "{{.Status}}")" ]; }

# Memory and CPU are container settings, not image settings.
# They can be changed on the saved container, live, with no rebuild.
apply_limits() {
  if [ -z "$MEMORY" ] && [ -z "$CPUS" ]; then return 0; fi
  update_args=()
  if [ -n "$MEMORY" ]; then update_args+=(--memory "$MEMORY"); fi
  if [ -n "$CPUS" ]; then update_args+=(--cpus "$CPUS"); fi
  docker update "${update_args[@]}" kali-sandbox >/dev/null || die "could not update limits"
  echo "Limits updated, no rebuild, files kept."
}

# Mounts cannot be added to an existing container. They need a recreate.
# The persistent box always saves home, so a missing home mount needs one too.
# GPU cannot be added to or removed from an existing container either.
# A box created with --gpus all keeps that request, so starting it on a
# machine without a usable GPU fails even when this run does not ask for one.
needs_recreate() {
  mounts="$(docker inspect -f '{{ range .Mounts }}{{ .Destination }} {{ end }}' kali-sandbox)"
  case " $mounts " in
    *" /home/kali/shared "*) shared_ok=1 ;;
    *) shared_ok=0 ;;
  esac
  case " $mounts " in
    *" /home/kali "*) home_ok=1 ;;
    *) home_ok=0 ;;
  esac
  devreq="$(docker inspect -f '{{json .HostConfig.DeviceRequests}}' kali-sandbox)"
  case "$devreq" in
    *[Gg][Pp][Uu]*) gpu_ok=1 ;;
    *) gpu_ok=0 ;;
  esac
  if [ "$SHARED" = 1 ] && [ "$shared_ok" = 0 ]; then return 0; fi
  if [ "$SHARED" = 0 ] && [ "$shared_ok" = 1 ]; then return 0; fi
  if [ "$home_ok" = 0 ]; then return 0; fi
  if [ "$GPU" = 1 ] && [ "$gpu_ok" = 0 ]; then return 0; fi
  if [ "$GPU" = 0 ] && [ "$gpu_ok" = 1 ]; then return 0; fi
  return 1
}

run_args() {
  args=(run -d --name kali-sandbox --hostname kali-sandbox
    --privileged --restart no)
  if [ "$GPU" = 1 ]; then args+=(--gpus all); fi
  args+=(-v kali-home:/home/kali)
  # Only pass USB through if the host has it. On a Linux host
  # without /dev/bus/usb, docker run fails instead of starting.
  if [ "$(uname -s)" = "Linux" ] && [ -e /dev/bus/usb ]; then args+=(--device /dev/bus/usb -v /dev/bus/usb:/dev/bus/usb); fi
  if [ "$SHARED" = 1 ]; then args+=(-v "$PWD/shared:/home/kali/shared"); fi
  if [ -n "$MEMORY" ]; then args+=(--memory "$MEMORY"); fi
  if [ -n "$CPUS" ]; then args+=(--cpus "$CPUS"); fi
  args+=(kali-sandbox:latest)
}

# Open a shell in the persistent box, starting it first if needed.
# With --fresh, run a one-off box instead, deleted on exit,
# saved home untouched.
cmd_cli() {
  need_docker
  # Make sure shared exists and is owned by the user. If it
  # is missing, Docker creates it root-owned and kali cannot
  # write to it.
  mkdir -p "$PWD/shared"
  ensure_image
  # Pass the host terminal type through, so arrow keys and
  # history work in the shell instead of printing escape codes.
  term="${TERM:-xterm-256color}"
  if [ "$FRESH" = 1 ]; then
    args=(run --rm -it --privileged --hostname kali-sandbox -e TERM="$term")
    if [ "$GPU" = 1 ]; then args+=(--gpus all); fi
    if [ "$(uname -s)" = "Linux" ] && [ -e /dev/bus/usb ]; then args+=(--device /dev/bus/usb -v /dev/bus/usb:/dev/bus/usb); fi
    if [ "$SHARED" = 1 ]; then args+=(-v "$PWD/shared:/home/kali/shared"); fi
    if [ -n "$MEMORY" ]; then args+=(--memory "$MEMORY"); fi
    if [ -n "$CPUS" ]; then args+=(--cpus "$CPUS"); fi
    args+=(kali-sandbox:latest bash)
    docker "${args[@]}"
    return 0
  fi
  if container_running; then
    apply_limits
    if needs_recreate; then echo "Note: mount or GPU changes need a restart. Run stop, then run again with the new flags."; fi
  elif container_exists; then
    if needs_recreate; then
      echo "Recreating the container. Home in the saved volume is kept."
      docker rm kali-sandbox >/dev/null || die "could not remove the old container"
      run_args
      docker "${args[@]}" >/dev/null || die "docker run failed"
    else
      apply_limits
      docker start kali-sandbox >/dev/null || die "could not start the saved container"
    fi
  else
    run_args
    docker "${args[@]}" >/dev/null || die "docker run failed"
  fi
  container_running || { docker logs --tail 50 kali-sandbox >&2; die "container did not stay up, see logs above"; }
  docker exec -it -e TERM="$term" kali-sandbox bash || true
  echo "Shell closed. The box is still running. Run ./manage.sh stop to remove it."
}

cmd_stop() {
  need_docker
  docker stop kali-sandbox >/dev/null 2>&1 || true
  docker rm kali-sandbox >/dev/null 2>&1 || true
  echo "Stopped. Image and saved home are kept."
}

cmd_reset() {
  need_docker
  printf "Delete the sandbox container, image and saved home? [y/N] "
  read -r ans
  [ "${ans:-}" = "y" ] || [ "${ans:-}" = "Y" ] || { echo "Cancelled."; exit 0; }
  docker rm -f kali-sandbox >/dev/null 2>&1 || true
  docker rmi kali-sandbox:latest >/dev/null 2>&1 || true
  docker volume rm kali-home >/dev/null 2>&1 || true
  echo "Reset done. Run ./manage.sh to rebuild fresh."
}

# reset removes the sandbox image but keeps the downloaded
# Kali base image, so the next build is fast. purge removes
# that too, for a full clean up. Files in ./shared are yours,
# they are untouched.
cmd_purge() {
  need_docker
  printf "Purge everything for the Kali sandbox, including the downloaded Kali base image? [y/N] "
  read -r ans
  [ "${ans:-}" = "y" ] || [ "${ans:-}" = "Y" ] || { echo "Cancelled."; exit 0; }
  docker rm -f kali-sandbox >/dev/null 2>&1 || true
  docker rmi kali-sandbox:latest >/dev/null 2>&1 || true
  docker volume rm kali-home >/dev/null 2>&1 || true
  docker rmi kalilinux/kali-rolling:latest >/dev/null 2>&1 || true
  echo "Purged. Container, image, saved home, and the Kali base image are gone."
  echo "Files in ./shared are untouched."
  echo "To reclaim more Docker disk, run: docker system prune -a --volumes"
  echo "Note: that removes all unused Docker images and volumes, not just the sandbox."
}

usage() { sed -n '2,9p' "$0"; }

# No arguments prints help. Flags open a shell without
# needing cli, and cli is accepted too but means the same.
cmd="help"
if [ "$#" -gt 0 ]; then
  case "$1" in
    stop|reset|purge|help|--help|-h) cmd="$1"; shift ;;
    cli) cmd="cli"; shift ;;
    --*) cmd="cli" ;;
    *) die "unknown command: $1 (try ./manage.sh help)" ;;
  esac
fi
while [ "$#" -gt 0 ]; do
  case "$1" in
    --shared) SHARED=1 ;;
    --fresh) FRESH=1 ;;
    --gpu) GPU=1 ;;
    --memory) MEMORY="${2:-}"; [ -z "$MEMORY" ] && die "--memory needs a value, for example --memory 4g"; shift ;;
    --cpus) CPUS="${2:-}"; [ -z "$CPUS" ] && die "--cpus needs a value, for example --cpus 2"; shift ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done

case "$cmd" in
  cli) cmd_cli ;;
  stop) cmd_stop ;;
  reset) cmd_reset ;;
  purge) cmd_purge ;;
  help|--help|-h) usage ;;
esac
