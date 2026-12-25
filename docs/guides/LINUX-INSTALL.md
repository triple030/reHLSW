# Installing reHLSW on Linux

reHLSW is available as native `.deb` and `.rpm` packages, as a portable `.tar.gz` archive for `x86_64` (`amd64`) and `aarch64` (`arm64`), and as a Flatpak build manifest.

## Debian and Ubuntu (APT)

Add the signing key and APT repository:

```bash
curl -fsSL https://triple030.github.io/reHLSW/apt/rehlsw.gpg | sudo tee /usr/share/keyrings/rehlsw.gpg >/dev/null
echo "deb [signed-by=/usr/share/keyrings/rehlsw.gpg] https://triple030.github.io/reHLSW/apt stable main" | sudo tee /etc/apt/sources.list.d/rehlsw.list
sudo apt-get update
```

Install the GTK 3 desktop application:

```bash
sudo apt-get install rehlsw
```

To install a downloaded `.deb` file directly from GitHub Releases:

```bash
sudo apt-get install ./rehlsw_1.0.0_amd64.deb
```

## Fedora, RHEL, Rocky, and AlmaLinux (DNF)

Add the DNF repository:

```bash
sudo curl -fsSL https://triple030.github.io/reHLSW/rpm/rehlsw.repo -o /etc/yum.repos.d/rehlsw.repo
```

Install the desktop application:

```bash
sudo dnf install rehlsw
```

To install a downloaded `.rpm` file directly:

```bash
sudo dnf install ./rehlsw-1.0.0-1.x86_64.rpm
```

## Flatpak

Build or install from the Flatpak manifest in `packaging/linux/io.github.triple030.reHLSW.yml` (the release archive SHA-256 checksums in the manifest will be filled in after the `v1.0.0` release is published):

```bash
flatpak-builder --user --install --force-clean build-dir packaging/linux/io.github.triple030.reHLSW.yml
flatpak run io.github.triple030.reHLSW
```

If you launch local game installations outside the Flatpak sandbox, grant read access to your game folder:

```bash
flatpak override --user --filesystem=/path/to/games:ro io.github.triple030.reHLSW
```

## Portable archive (.tar.gz)

Unpack the release archive and run `./rehlsw`:

```bash
tar -xzf rehlsw-1.0.0-linux-x64.tar.gz
cd reHLSW
./rehlsw
```

Portable archives keep settings in `data/user/` next to the binary. Set `REHLSW_DATA=/path/to/dir` to override the data folder.

## Configuration and updates

System `.deb` and `.rpm` packages store user settings, favorites, history, and custom themes in `~/.config/rehlsw` (or `$XDG_CONFIG_HOME/rehlsw`). Flatpak builds store them inside the sandbox config directory at `~/.var/app/io.github.triple030.reHLSW/config/rehlsw`.

When installed through APT, DNF, or Flatpak, reHLSW detects the package-managed environment and disables its built-in updater. Update through `apt-get upgrade`, `dnf upgrade`, or `flatpak update`.
