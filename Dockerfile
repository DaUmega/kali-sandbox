# kali-sandbox
# Headless Kali Linux, persistent by default.
# Build: ./manage.sh cli (builds on first use)
# Run: ./manage.sh cli, then you get a shell in the box.

FROM kalilinux/kali-rolling

ENV DEBIAN_FRONTEND=noninteractive
ENV USER=kali
# A sane default terminal type, so arrow keys and history work
# in shells inside the box instead of printing escape codes.
ENV TERM=xterm-256color

# Kali's headless toolset: the command line tools, no desktop
# and no GUI apps. That is nmap, Metasploit, sqlmap, Hydra,
# and the rest. GUI tools like Burp and BloodHound CE are not
# included, they need a desktop.
# nano and vim are added explicitly: the headless metapackage
# does not include them, and the Docker base image is stripped
# down, so a plain install has no text editor at all.
# ncurses-term provides the terminfo database, so terminals
# inside the box understand arrow keys and history.
RUN apt-get update && apt-get install -y --no-install-recommends \
    kali-linux-headless \
    nano \
    vim \
    ncurses-term \
    sudo \
  && apt-get clean \
  && rm -rf /var/lib/apt/lists/*

RUN useradd -m -s /bin/bash kali \
  && echo "kali ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/kali \
  && chmod 0440 /etc/sudoers.d/kali

RUN mkdir -p /home/kali/shared \
  && chown -R kali:kali /home/kali

USER kali
WORKDIR /home/kali

# Keep the box alive so you can exec a shell into it.
CMD ["sleep", "infinity"]
