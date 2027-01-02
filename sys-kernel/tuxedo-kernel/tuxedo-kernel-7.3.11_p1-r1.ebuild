# Copyright 2020-2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

KERNEL_IUSE_GENERIC_UKI=1

inherit kernel-build toolchain-funcs verify-sig

BASE_P=linux-${PV%.*}
PATCH_PV=${PV%_p*}
PATCHSET=linux-gentoo-patches-7.3.11_p1
# https://koji.fedoraproject.org/koji/packageinfo?packageID=8
# forked to git.gentoo.org:fork/fedora/kernel
CONFIG_VER=7.3.5-gentoo
GENTOO_CONFIG_P=gentoo-kernel-config-g19
SHA256SUM_DATE=20261223
# Debian kconfig commit from:
# https://salsa.debian.org/kernel-team/linux/-/tree/debian/latest/debian/
DEBIAN_COMMIT=d9d0c4f7eab1b424d98882928f7bf655b355234d
# TUX's own delta over the base: three bugfix patches plus one KConfig
# fragment, pinned to their newest tag for this release.  Bumping this
# package means taking the matching gentoo-kernel ebuild and touching only
# the TUX delta lines (TUX_REV, distfile names/TUX_FILES, TUX_CONFIG).
# DELTA: TUX tagged this release as debian/7.3.11-1+tux1, so the ref is
# derived from ${PV}.  Its three-patch changeset is byte-identical to
# debian/7.3.9-1+tux2 (and debian/7.3.10-1+tux1), so the 7.3.9-qualified
# distfile names and existing hashes are reused.  The 7.3 -> 7.3.11
# kernel.org delta touches drm_vblank.c in hunks around 1303, 1323, 2179
# and 2220, not the drm_vblank_restore region at 1570 that 0002 edits;
# it touches drivers/nvme/host/pci.c away from the 0003 hunks, and
# intel_rc6.c is untouched.  The Gentoo 7.3.11_p1 patchset touches none of
# these files.
# PATCHSET is 7.3.11_p1 from gentoo-kernel-7.3.11_p1; ${PV} stays at
# the plain upstream 7.3.11 so the virtual provider matches.
# EXTRAVERSION is derived from ${PV#${PATCH_PV}} in src_prepare();
# CONFIG_LOCALVERSION adds -tuxedo-dist.
TUX_REV="debian%2F${PV%_p*}-1%2Btux1"
TUX_RAW="https://gitlab.com/tuxedocomputers/development/packages/linux/-/raw/${TUX_REV}/debian"
SRC_URI+="
	${TUX_RAW}/patches-txos/0001-drm-i915-rc6-Disable-RC6-for-TUXEDO-InfinityBook-Pro.patch
		-> tuxedo-7.3.9-0001.patch
	${TUX_RAW}/patches-txos/0002-drm-ensure-that-vblank-diff-is-never-negative.patch
		-> tuxedo-7.3.9-0002.patch
	${TUX_RAW}/patches-txos/0003-nvme-pci-Add-NVMe-IDs-and-TUXEDO-IBP-Gen9-10-Intel.patch
		-> tuxedo-7.3.9-0003.patch
	${TUX_RAW}/config/amd64/config.txos
		-> tuxedo-config-amd64.config
		"
TUX_FILES=( tuxedo-7.3.9-0001.patch tuxedo-7.3.9-0002.patch tuxedo-7.3.9-0003.patch )
TUX_CONFIG="tuxedo-config-amd64.config"

DESCRIPTION="Linux kernel built with Gentoo patches plus TUX's delta"
HOMEPAGE="
	https://wiki.gentoo.org/wiki/Project:Distribution_Kernel
	https://www.kernel.org/
"
SRC_URI+="
	https://cdn.kernel.org/pub/linux/kernel/v$(ver_cut 1).x/${BASE_P}.tar.xz
	https://cdn.kernel.org/pub/linux/kernel/v$(ver_cut 1).x/patch-${PATCH_PV}.xz
	https://distfiles.gentoo.org/pub/proj/dist-kernel/patchsets/$(ver_cut 1-2)/${PATCHSET}.tar.xz
	https://gitweb.gentoo.org/proj/dist-kernel/gentoo-kernel-config.git/snapshot/${GENTOO_CONFIG_P}.tar.bz2
	https://distfiles.gentoo.org/pub/proj/dist-kernel/config/fedora-kernel-config-${CONFIG_VER}.tar.xz
	https://salsa.debian.org/kernel-team/linux/-/archive/${DEBIAN_COMMIT}/linux-${DEBIAN_COMMIT}.tar.bz2
	verify-sig? (
		https://kernel.org/pub/linux/kernel/v$(ver_cut 1).x/sha256sums.asc
			-> linux-$(ver_cut 1).x-sha256sums-${SHA256SUM_DATE}.asc
	)
"
S=${WORKDIR}/${BASE_P}

KEYWORDS="~amd64"
IUSE="debug hardened"
REQUIRED_USE="
	hppa? ( savedconfig )
	mips? ( savedconfig )
"

# Keeping the provider role for virtual/dist-kernel-<PV> unique: without this
# portage re-pulls another kernel flavour whenever @module-rebuild is resolved.
RDEPEND="
		!sys-kernel/gentoo-kernel:${SLOT}
		!sys-kernel/gentoo-kernel-bin:${SLOT}
		!sys-kernel/vanilla-kernel:${SLOT}
		"
BDEPEND="
	debug? ( dev-util/pahole )
	verify-sig? ( >=sec-keys/openpgp-keys-kernel-20250702 )
"
PDEPEND="
	>=virtual/dist-kernel-${PV}
"

QA_FLAGS_IGNORED="
	usr/src/linux-.*/scripts/gcc-plugins/.*.so
	usr/src/linux-.*/vmlinux
	usr/src/linux-.*/arch/powerpc/kernel/vdso.*/vdso.*.so.dbg
"

VERIFY_SIG_OPENPGP_KEY_PATH=/usr/share/openpgp-keys/kernel.org.asc

src_unpack() {
	if use verify-sig; then
		cd "${DISTDIR}" || die
		verify-sig_verify_signed_checksums \
			"linux-$(ver_cut 1).x-sha256sums-${SHA256SUM_DATE}.asc" \
			sha256 "${BASE_P}.tar.xz patch-${PATCH_PV}.xz"
		cd "${WORKDIR}" || die
	fi

	default
}

src_prepare() {
	local patch
	eapply "${WORKDIR}/patch-${PATCH_PV}"
	eapply "${WORKDIR}/${PATCHSET}"

	# TUX fixes on top, in their series order (see TUX_FILES)
	local tux_patch
	for tux_patch in "${TUX_FILES[@]}"; do
		eapply "${DISTDIR}/${tux_patch}"
	done

	default

	# add Gentoo patchset version
	local extraversion=${PV#${PATCH_PV}}
	sed -i -e "s:^\(EXTRAVERSION =\).*:\1 ${extraversion/_/-}:" Makefile || die

	local biendian=false
	local merge_configs=()

	# prepare the default config
	case ${ARCH} in
		hppa | mips)
			> .config || die
		;;
		alpha)
			cp "${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/config" .config || die
			merge_configs+=(
				"${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/alpha/config"
			)
			;;
		amd64)
			cp "${WORKDIR}/fedora-kernel-config-${CONFIG_VER}/kernel-x86_64-fedora.config" .config || die
			;;
		arm)
			cp "${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/config" .config || die
			merge_configs+=(
				"${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/armhf/config" \
				"${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/armhf/config.armmp-lpae"
			)
			;;
		arm64)
			cp "${WORKDIR}/fedora-kernel-config-${CONFIG_VER}/kernel-aarch64-fedora.config" .config || die
			biendian=true
			;;
		loong)
			cp "${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/config" .config || die
			merge_configs+=(
				"${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/loong64/config"
			)
			;;
		m68k)
			cp "${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/config" .config || die
			merge_configs+=(
				"${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/m68k/config"
			)
			;;
		ppc)
			cp "${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/config" .config || die
			merge_configs+=(
				"${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/powerpc/config"
			)
			;;
		ppc64)
			cp "${WORKDIR}/fedora-kernel-config-${CONFIG_VER}/kernel-ppc64le-fedora.config" .config || die
			biendian=true
			;;
		riscv)
			cp "${WORKDIR}/fedora-kernel-config-${CONFIG_VER}/kernel-riscv64-fedora.config" .config || die
			;;
		s390)
			cp "${WORKDIR}/fedora-kernel-config-${CONFIG_VER}/kernel-s390x-fedora.config" .config || die
			;;
		sparc)
			cp "${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/config" .config || die
			merge_configs+=(
				"${WORKDIR}/linux-${DEBIAN_COMMIT}/debian/config/sparc64/config"
			)
			;;
		x86)
			cp "${WORKDIR}/fedora-kernel-config-${CONFIG_VER}/kernel-i686-fedora.config" .config || die
			;;
		*)
			die "Unsupported arch ${ARCH}"
			;;
	esac

	local myversion="-tuxedo-dist"
	use hardened && myversion+="-hardened"
	echo "CONFIG_LOCALVERSION=\"${myversion}\"" > "${T}"/version.config || die
	local dist_conf_path="${WORKDIR}/${GENTOO_CONFIG_P}"

	merge_configs+=(
		"${T}"/version.config
		"${dist_conf_path}"/base.config
		"${dist_conf_path}"/6.12+.config
	)
	use debug || merge_configs+=(
		"${dist_conf_path}"/no-debug.config
	)
	if use hardened; then
		merge_configs+=( "${dist_conf_path}"/hardened-base.config )

		tc-is-gcc && merge_configs+=( "${dist_conf_path}"/hardened-gcc-plugins.config )

		if [[ -f "${dist_conf_path}/hardened-${ARCH}.config" ]]; then
			merge_configs+=( "${dist_conf_path}/hardened-${ARCH}.config" )
		fi
	fi

	# this covers ppc64 and aarch64_be only for now
	if [[ ${biendian} == true && $(tc-endian) == big ]]; then
		merge_configs+=( "${dist_conf_path}/big-endian.config" )
	fi

	use secureboot && merge_configs+=(
		"${dist_conf_path}/secureboot.config"
		"${dist_conf_path}/zboot.config"
	)

	use amd64 && merge_configs+=( "${DISTDIR}/${TUX_CONFIG}" )
	kernel-build_merge_configs "${merge_configs[@]}"
}

src_install() {
	kernel-build_src_install

	exeinto /usr/lib/kernel/install.d
	doexe "${FILESDIR}/95-tuxedo-version.install"
}
