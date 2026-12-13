# Copyright 1999-2017 Gentoo Foundation
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit go-module desktop xdg-utils

KEYWORDS="~amd64"
DESCRIPTION="Dabri • Native Linux Speech-to-Text (STT) • Offline, Privacy-First"
HOMEPAGE="https://github.com/AshBuk/${PN}"
SRC_URI="https://github.com/AshBuk/${PN}/archive/v${PV}.tar.gz -> ${PN}-${PV}.tar.gz"
SRC_URI+=" https://digital-competence.de/fcool-overlay/${PN}-${PV}-vendor.tar.xz"
# transcribe.cpp source. Since 2.5.0 dabri also runs the model families
# whisper.cpp cannot (e.g. Parakeet Ultra) through transcribe.cpp, which it
# builds into one private shared library, libdabri-transcribe.so, with its own
# bash-scripts/build-transcribe.sh: that compiles transcribe.cpp with -fPIC and
# bundles libtranscribe.a plus transcribe.cpp's vendored ggml into a single .so
# with the ggml symbols hidden, so transcribe.cpp's ggml (a different version
# from whisper.cpp's) can coexist with whisper.cpp's in one process. Vendored so
# the build stays network-free; the version dabri pins is TRANSCRIBE_CPP_REF.
SRC_URI+=" https://digital-competence.de/fcool-overlay/${PN}-${PV}-transcribe.tar.xz"
LICENSE="Apache-2.0"
SLOT="0"
IUSE=""

# transcribe.cpp release dabri builds against (matches its Makefile's
# TRANSCRIBE_CPP_REF); the vendor tarball unpacks to transcribe.cpp-${TRANSCRIBE_PV}
TRANSCRIBE_PV=0.4.2

BDEPEND="
	>=dev-lang/go-1.26.0
	dev-build/cmake
	dev-build/ninja
	dev-util/vulkan-headers
	dev-util/spirv-headers
	media-libs/shaderc
"
DEPEND=">=app-accessibility/whisper-cpp-1.9.4
>=sys-apps/dbus-1.16.2
>=x11-misc/xdotool-4.20251130.1
>=media-sound/alsa-utils-1.2.13
>=dev-libs/libayatana-appindicator-0.5.94
>=x11-libs/libnotify-0.8.7
>=gui-apps/wl-clipboard-2.2.1
>=x11-misc/ydotool-1.0.4
>=sci-libs/openblas-0.3
>=media-libs/vulkan-loader-1.3
"

src_compile() {
	# Build dabri's private libdabri-transcribe.so from the vendored
	# transcribe.cpp source with dabri's own build script (unmodified: it links
	# OpenBLAS and the Vulkan backend). It writes libdabri-transcribe.so and
	# transcribe.h into ${transcribe_out}.
	local transcribe_src="${WORKDIR}/transcribe.cpp-${TRANSCRIBE_PV}"
	local transcribe_out="${S}/lib"
	bash bash-scripts/build-transcribe.sh "${transcribe_src}" "${transcribe_out}" || die

	# whisper-cpp installs its headers and libraries in its own directories
	local whisper_inc="${EPREFIX}/usr/include/whisper.cpp"
	local whisper_lib="${EPREFIX}/usr/$(get_libdir)/whisper.cpp"
	# libdabri-transcribe.so is built into ${transcribe_out} and installed into
	# its own libdir at runtime; the rpath baked into the binary must point at
	# that runtime location, while -L points at where it lives during the build.
	local transcribe_lib="${EPREFIX}/usr/$(get_libdir)/dabri"
	CGO_ENABLED=1 CGO_CFLAGS="${CGO_CFLAGS} -I${whisper_inc} -I${transcribe_out}" CGO_LDFLAGS="-lwhisper -lggml -lggml-cpu -lggml-vulkan" ego build -v \
        -tags systray \
        -ldflags "-s -w -X github.com/AshBuk/${PN}/v2/internal/version.Version=${PV} -linkmode=external -extldflags '-L${whisper_lib} -L${transcribe_out} -Wl,-rpath,${whisper_lib} -Wl,-rpath,${transcribe_lib}'" \
        -o "${PN}" \
        ./cmd/${PN}
}

src_install() {
	dobin "${S}/${PN}"
	# the private transcribe backend, located at runtime through the rpath the
	# binary was linked with
	insinto "/usr/$(get_libdir)/dabri"
	doins "${S}/lib/libdabri-transcribe.so"
	domenu io.github.ashbuk.${PN}.desktop
	doicon -s 128x128 icons/io.github.ashbuk.${PN}.png
	doicon -s scalable icons/io.github.ashbuk.${PN}.svg
	dodoc README.md	docs/*
}


pkg_postinst() {
    # Update XDG icon cache (for /usr/share/icons)
    xdg_icon_cache_update

    # Update .desktop database
    xdg_desktop_database_update
}

pkg_postrm() {
    # Update XDG icon cache
    xdg_icon_cache_update

    # Update .desktop database
    xdg_desktop_database_update
}
