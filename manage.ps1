# kali-sandbox manager for Windows PowerShell.
# macOS and Linux: use manage.sh instead.
# Usage:
#   .\manage.ps1 [-Shared] [-Fresh] [-Gpu] [-Memory 4g] [-Cpus 4]
#   .\manage.ps1 stop
#   .\manage.ps1 reset
#   .\manage.ps1 purge
# Default: 4g memory, 4 CPUs. Use 0 for no limit.
param(
  [Parameter(Position=0)][string]$Command = "cli",
  [switch]$Shared,
  [switch]$Fresh,
  [switch]$Gpu,
  [string]$Memory = "4g",
  [string]$Cpus = "4"
)

$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

# Make sure shared exists and is owned by the user. If it is
# missing, Docker creates it with the wrong owner and kali
# cannot write to it.
New-Item -ItemType Directory -Force -Path "$PSScriptRoot\shared" | Out-Null

# No arguments prints help. Flags open a shell without
# needing cli, and cli is accepted too but means the same.
if ($PSBoundParameters.Count -eq 0) { $Command = "help" }

# Native docker failures do not stop the script on their own,
# so check the exit code after every critical docker call.
function Assert-Ok {
  param([string]$What)
  if ($LASTEXITCODE -ne 0) {
    Write-Host "error: $What failed."
    exit 1
  }
}

function Need-Docker {
  if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Host "error: Docker not found. Install Docker Desktop from https://www.docker.com/products/docker-desktop/"
    exit 1
  }
  docker info | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Write-Host "error: Docker is installed but not running. Start Docker Desktop and wait for it to say Running."
    exit 1
  }
}

# Build on every start. Docker caches every unchanged layer, so
# this is fast and downloads nothing when nothing changed. But
# it means a changed Dockerfile actually gets built, instead of
# the script silently reusing a stale image.
# If the build makes a new image, the old container was made
# from the old image, so it is removed and recreated. Home in
# the saved volume is kept.
function Ensure-Image {
  Need-Docker
  $oldId = docker image inspect -f "{{.Id}}" kali-sandbox:latest 2>$null
  if ($LASTEXITCODE -ne 0) { $oldId = "" }
  docker build -t kali-sandbox:latest .
  Assert-Ok "docker build"
  $newId = docker image inspect -f "{{.Id}}" kali-sandbox:latest 2>$null
  if ($LASTEXITCODE -ne 0) { $newId = "" }
  $exists = docker ps -a --filter "name=^kali-sandbox$" --format "{{.Status}}"
  if ($oldId -and $newId -and ($oldId -ne $newId) -and $exists) {
    Write-Host "Image changed, recreating the container. Home in the saved volume is kept."
    docker rm -f kali-sandbox | Out-Null
    Assert-Ok "docker rm"
  }
}

function Apply-Limits {
  if (-not $Memory -and -not $Cpus) { return }
  $updateArgs = @("update")
  if ($Memory) { $updateArgs += "--memory", $Memory }
  if ($Cpus) { $updateArgs += "--cpus", $Cpus }
  $updateArgs += "kali-sandbox"
  docker $updateArgs | Out-Null
  Assert-Ok "docker update"
  Write-Host "Limits updated, no rebuild, files kept."
}

# Mounts cannot be added to an existing container. They need a recreate.
# The persistent box always saves home, so a missing home mount needs one too.
# GPU cannot be added to or removed from an existing container either.
# A box created with --gpus all keeps that request, so starting it on a
# machine without a usable GPU fails even when this run does not ask for one.
function Test-NeedsRecreate {
  $mounts = docker inspect -f "{{ range .Mounts }}{{ .Destination }} {{ end }}" kali-sandbox
  $destinations = $mounts -split "\s+" | Where-Object { $_ }
  if ($Shared -and -not ($destinations -contains "/home/kali/shared")) { return $true }
  if ((-not $Shared) -and ($destinations -contains "/home/kali/shared")) { return $true }
  if (-not ($destinations -contains "/home/kali")) { return $true }
  $devReq = docker inspect -f "{{json .HostConfig.DeviceRequests}}" kali-sandbox
  $hasGpu = $devReq -match "gpu"
  if ($Gpu -and -not $hasGpu) { return $true }
  if ((-not $Gpu) -and $hasGpu) { return $true }
  return $false
}

function Get-RunArgs {
  $runArgs = @("run", "-d", "--name", "kali-sandbox", "--hostname", "kali-sandbox",
    "--privileged", "--restart", "no")
  if ($Gpu) { $runArgs += "--gpus", "all" }
  $runArgs += "-v", "kali-home:/home/kali"
  if ($Shared) { $runArgs += "-v", "$PWD\shared:/home/kali/shared" }
  if ($Memory) { $runArgs += "--memory", $Memory }
  if ($Cpus) { $runArgs += "--cpus", $Cpus }
  $runArgs += "kali-sandbox:latest"
  return $runArgs
}

# Open a shell in the persistent box, starting it first if needed.
# With -Fresh, run a one-off box instead, deleted on exit,
# saved home untouched.
function Invoke-Cli {
  Need-Docker
  Ensure-Image
  # Pass a terminal type through, so arrow keys and history
  # work in the shell instead of printing escape codes.
  $term = if ($env:TERM) { $env:TERM } else { "xterm-256color" }
  if ($Fresh) {
    $runArgs = @("run", "--rm", "-it", "--privileged", "--hostname", "kali-sandbox", "-e", "TERM=$term")
    if ($Gpu) { $runArgs += "--gpus", "all" }
    if ($Shared) { $runArgs += "-v", "$PWD\shared:/home/kali/shared" }
    if ($Memory) { $runArgs += "--memory", $Memory }
    if ($Cpus) { $runArgs += "--cpus", $Cpus }
    $runArgs += "kali-sandbox:latest", "bash"
    docker $runArgs
    Assert-Ok "docker run"
    return
  }
  $running = docker ps --filter "name=^kali-sandbox$" --format "{{.Status}}"
  if ($running) {
    Apply-Limits
    if (Test-NeedsRecreate) { Write-Host "Note: mount or GPU changes need a restart. Run stop, then run again with the new flags." }
  } else {
    $exists = docker ps -a --filter "name=^kali-sandbox$" --format "{{.Status}}"
    if ($exists) {
      if (Test-NeedsRecreate) {
        Write-Host "Recreating the container. Home in the saved volume is kept."
        docker rm kali-sandbox | Out-Null
        Assert-Ok "docker rm"
        $runArgs = Get-RunArgs
        docker $runArgs | Out-Null
        Assert-Ok "docker run"
      } else {
        Apply-Limits
        docker start kali-sandbox | Out-Null
        Assert-Ok "docker start"
      }
    } else {
      $runArgs = Get-RunArgs
      docker $runArgs | Out-Null
      Assert-Ok "docker run"
    }
  }
  $running = docker ps --filter "name=^kali-sandbox$" --format "{{.Status}}"
  if (-not $running) {
    docker logs --tail 50 kali-sandbox
    Write-Host "error: container did not stay up, see logs above."
    exit 1
  }
  docker exec -it -e "TERM=$term" kali-sandbox bash
  Write-Host "Shell closed. The box is still running. Run .\manage.ps1 stop to remove it."
}

switch ($Command) {
  "cli" { Invoke-Cli }
  "stop" {
    Need-Docker
    docker stop kali-sandbox 2>$null | Out-Null
    docker rm kali-sandbox 2>$null | Out-Null
    Write-Host "Stopped. Image and saved home are kept."
  }
  "reset" {
    Need-Docker
    $answer = Read-Host "Delete the sandbox container, image and saved home? Type y to confirm"
    if ($answer -ne "y" -and $answer -ne "Y") { Write-Host "Cancelled."; break }
    docker rm -f kali-sandbox 2>$null | Out-Null
    docker rmi kali-sandbox:latest 2>$null | Out-Null
    docker volume rm kali-home 2>$null | Out-Null
    Write-Host "Reset done. Run .\manage.ps1 to rebuild fresh."
  }
  "purge" {
    Need-Docker
    $answer = Read-Host "Purge everything for the Kali sandbox, including the downloaded Kali base image? Type y to confirm"
    if ($answer -ne "y" -and $answer -ne "Y") { Write-Host "Cancelled."; break }
    docker rm -f kali-sandbox 2>$null | Out-Null
    docker rmi kali-sandbox:latest 2>$null | Out-Null
    docker volume rm kali-home 2>$null | Out-Null
    docker rmi kalilinux/kali-rolling:latest 2>$null | Out-Null
    Write-Host "Purged. Container, image, saved home, and the Kali base image are gone."
    Write-Host "Files in .\shared are untouched."
    Write-Host "To reclaim more Docker disk, run: docker system prune -a --volumes"
    Write-Host "Note: that removes all unused Docker images and volumes, not just the sandbox."
  }
  "help" {
    Write-Host "kali-sandbox manager for Windows"
    Write-Host ""
    Write-Host "  .\manage.ps1 [-Shared] [-Fresh] [-Gpu] [-Memory 4g] [-Cpus 4]   open a shell in the box"
    Write-Host "  .\manage.ps1 stop                        stop it, keep image and saved home"
    Write-Host "  .\manage.ps1 reset                       delete container, image and saved home"
    Write-Host "  .\manage.ps1 purge                       reset, plus delete the downloaded Kali base image"
    Write-Host ""
    Write-Host "  Default: 4g memory, 4 CPUs. Use 0 for no limit."
    Write-Host ""
    Write-Host "First time: install Docker Desktop from https://www.docker.com/products/docker-desktop/"
  }
  default {
    Write-Host "error: unknown command: $Command"
    exit 1
  }
}
