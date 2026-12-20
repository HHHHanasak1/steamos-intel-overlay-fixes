#!/bin/bash
# Builds gamescope with the patches next to this script (*.patch, applied in order at the end of prepare()) from Valve's
# SteamOS source package, with Valve's PKGBUILD and makepkg, in an Arch container that uses the SteamOS package
# repositories, so the binary links the same libraries as the stock /usr/bin/gamescope. Run it on the device as the
# normal user (rootless podman):
#   gamescope/build.sh [--stock-check]
# Work directory ~/gs-build (or $GS_BUILD):
#   src/      gamescope-$V.src.tar.gz and .sig, Valve's source package from
#             https://steamdeck-packages.steamos.cloud/archlinux-mirror/sources/jupiter-main/
#   mirrors/  made on the first run: the five git submodules the source package lacks (about 140 MB); the build itself
#             has no access to GitHub or freedesktop GitLab
#   out/      gamescope (stripped, as packaged), the package, build.log, pacman.log
#   pkgcache-main/  pacman's package cache (SteamOS main repositories)
# --stock-check also builds the unpatched package and compares it with /usr/bin/gamescope.
set -euo pipefail
V=3.17.2-1

if [ "${1:-}" != --inside ]; then
	HERE="$(cd "$(dirname "$0")" && pwd)"
	W=${GS_BUILD:-$HOME/gs-build}
	for f in "$W/src/gamescope-$V.src.tar.gz" "$W/src/gamescope-$V.src.tar.gz.sig"; do
		[ -s "$f" ] || { echo "missing $f (Valve's source package, see the top of $0)"; exit 1; }
	done
	mkdir -p "$W/mirrors" "$W/out" "$W/pkgcache-main"
	# path, upstream URL, the commit the gamescope tag pins (git ls-tree <tag> <path> in the package's gamescope repo; the same for 3.17.1 and 3.17.2)
	while read -r path url sha; do
		d="$W/mirrors/$(basename "$path").git"
		git --git-dir="$d" cat-file -e "$sha^{commit}" 2>/dev/null && continue
		rm -rf "$d"; git init -q --bare "$d"
		git --git-dir="$d" fetch -q --depth 1 "$url" "$sha"
		git --git-dir="$d" update-ref refs/heads/pinned "$sha"
		echo "mirror $path: $sha ($(du -sh "$d" | cut -f1))"
	done <<'L'
subprojects/vkroots https://github.com/Joshua-Ashton/vkroots 20733b938267dcac60f6ac105dbb757f9cc8df9c
subprojects/libdisplay-info https://gitlab.freedesktop.org/emersion/libdisplay-info c67a3e9bedb05ab61c7443704a1a107e76254595
subprojects/openvr https://github.com/ValveSoftware/openvr.git ff87f683f41fe26cc9353dd9d9d7028357fd8e1a
src/reshade https://github.com/Joshua-Ashton/reshade 696b14cd6006ae9ca174e6164450619ace043283
thirdparty/SPIRV-Headers https://github.com/KhronosGroup/SPIRV-Headers/ d790ced752b5bfc06b6988baadef6eb2d16bdf96
L
	exec podman run --rm -v "$W":/w -v "$HERE":/patches:ro -v "$HERE/build.sh":/build.sh:ro \
		-v /etc/pacman.d/mirrorlist:/etc/pacman.d/mirrorlist.steamos:ro \
		-v /usr/share/pacman/keyrings:/usr/share/pacman/keyrings.steamos:ro \
		-v /usr/bin/gamescope:/stock/gamescope:ro \
		docker.io/library/archlinux:latest bash /build.sh --inside "$@"
fi

# ---- inside the container (root) ----
shift
exec > >(tee /w/out/build.log) 2>&1
echo "== $(date -Is) gamescope $V + $(cd /patches && echo *.patch)"
cat > /etc/pacman.conf <<'P'
[options]
Architecture = auto
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 10
CacheDir = /w/pkgcache-main/
[jupiter-main]
Include = /etc/pacman.d/mirrorlist.steamos
[holo-main]
Include = /etc/pacman.d/mirrorlist.steamos
[core-main]
Include = /etc/pacman.d/mirrorlist.steamos
[extra-main]
Include = /etc/pacman.d/mirrorlist.steamos
P
# packages and the source package are signature-checked: the Arch keys the image ships plus the device's Valve (holo) keys
cp /usr/share/pacman/keyrings.steamos/holo* /usr/share/pacman/keyrings/
pacman-key --init >/dev/null 2>&1
pacman-key --populate archlinux holo >/dev/null 2>&1
echo "== signature of the source package"
pacman-key --verify /w/src/gamescope-$V.src.tar.gz.sig /w/src/gamescope-$V.src.tar.gz
pacman -Syyuu --noconfirm >/w/out/pacman.log 2>&1
mkdir -p /build/srcinfo && tar -xzf /w/src/gamescope-$V.src.tar.gz -C /build/srcinfo gamescope/.SRCINFO
deps=$(awk -F' = ' '/^\t(make|check)?depends = /{print $2}' /build/srcinfo/gamescope/.SRCINFO | tr '\n' ' ')
# shellcheck disable=SC2086 # one word per package
pacman -S --noconfirm --needed base-devel git $deps >>/w/out/pacman.log 2>&1
pacman -Q glibc gcc meson pacman | tr '\n' ' '; echo

# The submodules the source package lacks come from the mirrors (the PKGBUILD itself points wlroots and libliftoff at
# the source package's copies). makepkg ignores the user's git config (GIT_CONFIG_GLOBAL=/dev/null) and reads
# MAKEPKG_GIT_CONFIG as the system config, so the URL rewrites go there.
cat > /build/gitconfig <<'G'
[include]
	path = /etc/makepkg.d/gitconfig
[safe]
	directory = *
[url "/w/mirrors/vkroots.git"]
	insteadOf = https://github.com/Joshua-Ashton/vkroots
[url "/w/mirrors/libdisplay-info.git"]
	insteadOf = https://gitlab.freedesktop.org/emersion/libdisplay-info
[url "/w/mirrors/openvr.git"]
	insteadOf = https://github.com/ValveSoftware/openvr.git
[url "/w/mirrors/reshade.git"]
	insteadOf = https://github.com/Joshua-Ashton/reshade
[url "/w/mirrors/SPIRV-Headers.git"]
	insteadOf = https://github.com/KhronosGroup/SPIRV-Headers/
G
# from here on nothing comes from those hosts: a submodule the mirrors miss fails instead of being downloaded
echo "0.0.0.0 github.com gitlab.freedesktop.org" >> /etc/hosts
useradd -m builder
chown builder: /build
# Valve's PKGBUILD stays as it is; PKGBUILD.oxp3 only appends the patches to its prepare()
cat > /build/PKGBUILD.oxp3 <<'EOF'
source "$startdir/PKGBUILD"
eval "_valve_prepare() $(declare -f prepare | tail -n +2)"
prepare() {
	_valve_prepare
	cd "$srcdir/$pkgname"
	local p
	for p in "$startdir"/oxp3-patches/*.patch; do
		echo "applying ${p##*/}"
		patch -Np1 -i "$p"
	done
}
EOF
# shellcheck disable=SC2016 # expanded by the builder's shell
runuser -u builder -- bash -euo pipefail -c '
export MAKEPKG_GIT_CONFIG=/build/gitconfig
cd /build
tar -xzf /w/src/gamescope-'"$V"'.src.tar.gz
cd gamescope
mkdir oxp3-patches && cp /patches/*.patch oxp3-patches/ && cp /build/PKGBUILD.oxp3 .
makepkg -p PKGBUILD.oxp3 --holdver --noconfirm
for m in subprojects/vkroots subprojects/libdisplay-info subprojects/openvr src/reshade thirdparty/SPIRV-Headers; do
	if [ -f "src/gamescope/.git/modules/$m/shallow" ]; then echo "submodule $m: from the mirror"; else echo "submodule $m: NOT from the mirror"; exit 1; fi
done
'
set +o pipefail
binary() { # <package> <file to write>: the packaged /usr/bin/gamescope
	rm -rf /build/x && mkdir /build/x && bsdtar -xf "$1" -C /build/x usr/bin/gamescope && cp /build/x/usr/bin/gamescope "$2"
}
cp /build/gamescope/gamescope-$V-x86_64.pkg.tar.zst /w/out/
binary /build/gamescope/gamescope-$V-x86_64.pkg.tar.zst /w/out/gamescope
echo "== result"
ls -l /w/out/gamescope /stock/gamescope
sha256sum /w/out/gamescope
readelf -p .comment /w/out/gamescope | grep GCC
strings -a /w/out/gamescope | grep -E "^${V%-*}\+? \(gcc" | head -1
diff <(readelf -d /stock/gamescope | grep NEEDED) <(readelf -d /w/out/gamescope | grep NEEDED) && echo "same libraries (DT_NEEDED) as the stock binary"

if [ "${1:-}" = --stock-check ]; then
	echo "== stock check: Valve's PKGBUILD alone (no patch), packaged the same way"
	runuser -u builder -- bash -euo pipefail -c '
	export MAKEPKG_GIT_CONFIG=/build/gitconfig
	rm -rf /build/stock && mkdir /build/stock && cd /build/stock
	tar -xzf /w/src/gamescope-'"$V"'.src.tar.gz && cd gamescope
	makepkg --holdver --noconfirm --nocheck >/build/stock.log 2>&1 || { tail -20 /build/stock.log; exit 1; }
	'
	binary /build/stock/gamescope/gamescope-$V-x86_64.pkg.tar.zst /w/out/gamescope-unpatched
	ls -l /w/out/gamescope-unpatched /stock/gamescope
	if cmp -s /w/out/gamescope-unpatched /stock/gamescope; then echo "the unpatched build is byte-identical to /usr/bin/gamescope"
	else
		echo "first difference: $(cmp /w/out/gamescope-unpatched /stock/gamescope | head -1); differing bytes: $(cmp -l /w/out/gamescope-unpatched /stock/gamescope | wc -l)"
		diff <(readelf -S -W /stock/gamescope | awk '$2 ~ /^\./ {print $2, $6}') <(readelf -S -W /w/out/gamescope-unpatched | awk '$2 ~ /^\./ {print $2, $6}') && echo "same sections and section sizes"
		objdump -d --no-show-raw-insn /stock/gamescope | sed 's/^ *[0-9a-f]*://' > /build/d1
		objdump -d --no-show-raw-insn /w/out/gamescope-unpatched | sed 's/^ *[0-9a-f]*://' > /build/d2
		echo "disassembly lines: stock $(wc -l < /build/d1), unpatched build $(wc -l < /build/d2), differing $(diff /build/d1 /build/d2 | grep -c '^[<>]')"
	fi
fi
echo "== $(date -Is) done"
