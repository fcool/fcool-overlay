# Copyright 2023 Ferdinand Kuhl

EAPI=8

PYTHON_COMPAT=( python3_{12..14} )
ROCM_VERSION="6.3"

inherit cmake cuda python-single-r1 rocm

DESCRIPTION="Qwen3.8-Flash-Next on any consumer hardware: one-click install for Windows / Linux. Strata inference engine, OpenAI/Anthropic API on localhost, optional image input."
HOMEPAGE="https://github.com/Niko1221/Strata"
# since 0.2.16 the checkout carries ggml in engine/third_party/strata-ggml (frozen at the llama.cpp commit
# named by engine/third_party/ggml/VERSION.txt), so the sources alone are enough: nothing else to download
SRC_URI="https://github.com/Niko1221/Strata/archive/v${PV}.tar.gz -> strata-${PV}.tar.gz"
S="${WORKDIR}/Strata-${PV}"
# since 0.2.16 the checkout has one folder per part (app/ engine/ terminal/ docs/ tools/): the engine's
# CMake tree is in engine/, the Terminal to install is in terminal/
CMAKE_USE_DIR="${S}/engine"

LICENSE="MIT"
SLOT="0"
KEYWORDS="~amd64 ~arm64"
IUSE="+cuda hip"
REQUIRED_USE="
	${PYTHON_REQUIRED_USE}
	^^ ( cuda hip )
	hip? ( ${ROCM_REQUIRED_USE} )
"

# The picture reader (strata-vision, its own CMake tree in terminal/tools/vision - Strata's own Qwen vision
# tower, no llama.cpp source) is built beside the engine and shipped inside the engine component package,
# which is where the Terminal looks for it (setup.py: <engine folder>/strata-vision). On cuda it is built
# with the engine's architectures (one program reads on the GPU with --gpu and on the CPU without it);
# on hip only the plain portable CPU reader is built - the HIP reader (strata-vision-hip) would need the
# untested HIP path and is left to upstream (see tools/packaging/build_cuda_linux.sh, build_hip_linux.sh).
# TODO: the hip backend is untested.

# The NemoChonk family (strata_control/nemochonk_family.py: COMPONENT strata-nemochonk, SHAPE nemochonk) is a
# THIRD CMake tree, engine/src/nemochonk, built beside the engine and the reader and shipped as a shape
# component: the Control looks for it under <components>/shapes/nemochonk/engine/, not beside the Strata
# engine (strata_control/shape_engine.py: DIR "shapes", root(shape) holds engine/<package>/).  Its program is
# the ncx target - the .strata v3.1 pack runtime that loads the family's Ultra / Compact packs - shipped under
# the name strata-nemochonk (tools/packaging/nemochonk/build.py: cmake_target() picks ncx when the tree builds
# it, and copies the binary under the package's name).  cuda only: the tree's own HIP path (NEMOCHONK_HIP) is
# the same untested HIP backend as above and is left to upstream (docs/NEMOCHONK.md).

COMMON_DEPEND="
	cuda? ( dev-util/nvidia-cuda-toolkit:= )
	hip? (
		>=dev-util/hip-${ROCM_VERSION}:=
		>=sci-libs/hipBLAS-${ROCM_VERSION}:=[${ROCM_USEDEP}]
		>=sci-libs/rocBLAS-${ROCM_VERSION}:=[${ROCM_USEDEP}]
	)
"
DEPEND="${COMMON_DEPEND}"
RDEPEND="
	${COMMON_DEPEND}
	${PYTHON_DEPS}
	$(python_gen_cond_dep '
		dev-python/textual[${PYTHON_USEDEP}]
		dev-python/jinja2[${PYTHON_USEDEP}]
		dev-python/numpy[${PYTHON_USEDEP}]
		dev-python/pillow[${PYTHON_USEDEP}]
		dev-python/psutil[${PYTHON_USEDEP}]
		dev-python/pyyaml[${PYTHON_USEDEP}]
		dev-python/regex[${PYTHON_USEDEP}]
		dev-python/requests[${PYTHON_USEDEP}]
		dev-python/tqdm[${PYTHON_USEDEP}]
		dev-python/truststore[${PYTHON_USEDEP}]
	')
"
BDEPEND="${PYTHON_DEPS}"

pkg_setup() {
	python-single-r1_pkg_setup
}

src_prepare() {
	use cuda && cuda_src_prepare
	cmake_src_prepare
}

src_configure() {
	# the engine package is unpacked on PCs that do not have the CUDA / ROCm toolkit's lib folders, so
	# it must look for its libraries beside itself, never in a folder of the build machine:
	# tools/packaging/elf_check.py refuses a RUNPATH entry like /opt/cuda/targets/.../lib (it hides a
	# library that is only there on the build box). The GPU runtime libraries are not bundled here -
	# they come from the system (see DEPEND), whose folders are in the ldconfig cache - so $ORIGIN
	# alone is enough and nothing of the build machine may stay in the RUNPATH
	# (upstream's own build_cuda_linux.sh passes the same three flags, see its shape_rpath)
	local mycmakeargs=(
		-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
		-DCMAKE_INSTALL_RPATH='$ORIGIN'
		# off, or CMake adds every -L folder of the link line (the toolkit's lib dirs) to the
		# install rpath as further RUNPATH entries and the check fails on those
		-DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF
		# ggml comes from the tree vendored in engine/third_party/strata-ggml: nothing to fetch, and no
		# -DSTRATA_GGML_DIR needed (it only still exists as an override for a llama.cpp checkout)
		-DSTRATA_BUILD_TESTS=OFF
		-DSTRATA_NATIVE_EXPERTS=ON
		-DSTRATA_ENABLE_CUDA=$(usex cuda)
		-DSTRATA_ENABLE_HIP=$(usex hip)
	)

	if use cuda; then
		cuda_add_sandbox -w
		# Build everything with the gcc nvcc supports: mixing a newer host g++ with nvcc's one
		# links against the older libstdc++ and fails with undefined std::atomic wait symbols
		local gccdir
		gccdir=$(cuda_gccdir) || die "no gcc supported by nvcc found"
		export CC="${gccdir}/gcc" CXX="${gccdir}/g++" CUDAHOSTCXX="${gccdir}/g++"
		# Same default as upstream's release builds; override with CUDAARCHS (e.g. "120")
		mycmakeargs+=(
			-DCMAKE_CUDA_ARCHITECTURES="${CUDAARCHS:-75;80;86;89;120}"
			-DSTRATA_Q6K_EXPERTS=ON
		)
	fi

	if use hip; then
		local hipclangpath
		hipclangpath=$(hipconfig --hipclangpath) || die "hipconfig --hipclangpath failed"
		mycmakeargs+=(
			-DCMAKE_HIP_COMPILER="${hipclangpath}/clang++"
			-DCMAKE_HIP_ARCHITECTURES="$(get_amdgpu_flags)"
		)
	fi

	cmake_src_configure

	# The picture reader (strata-vision): a second CMake tree, terminal/tools/vision, configured
	# and built beside the engine (see the note at the top of this ebuild).  cuda: STRATA_VISION_CUDA
	# with the engine's architectures, so the one program reads pictures on the GPU (--gpu) and on
	# the CPU; hip: only the plain portable CPU reader (the tree's own default) - no HIP runtime is
	# involved, the HIP reader (strata-vision-hip) is left to upstream's untested HIP path.
	local engine_build_dir="${BUILD_DIR}"
	CMAKE_USE_DIR="${S}/terminal/tools/vision"
	BUILD_DIR="${WORKDIR}/vision-build"
	mycmakeargs=(
		# RUNPATH $ORIGIN only: the reader runs from the component folder beside strata and must
		# not carry the build machine's toolkit lib dirs (tools/packaging/elf_check.py refuses
		# those; the same three flags as the engine's mycmakeargs above, and the tree sets the
		# same two properties on the target itself for UNIX)
		-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
		-DCMAKE_INSTALL_RPATH='$ORIGIN'
		-DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF
		# AVX2 baseline, runs on any AVX2 PC (the tree's default, passed as upstream's own build
		# scripts pass it): the CPU kernels pick their tier at run time (own/cpu_caps.h)
		-DSTRATA_PORTABLE=ON
	)
	if use cuda; then
		mycmakeargs+=(
			-DSTRATA_VISION_CUDA=ON
			-DCMAKE_CUDA_ARCHITECTURES="${CUDAARCHS:-75;80;86;89;120}"
		)
	fi
	cmake_src_configure
	CMAKE_USE_DIR="${S}/engine"
	BUILD_DIR="${engine_build_dir}"

	# The NemoChonk engine: the third CMake tree (see the note at the top of this ebuild).  cuda only; the
	# tree's HIP path is the same untested backend as above and stays with upstream.
	if use cuda; then
		local nemochonk_build_dir="${BUILD_DIR}"
		CMAKE_USE_DIR="${S}/engine/src/nemochonk"
		BUILD_DIR="${WORKDIR}/nemochonk-build"
		mycmakeargs=(
			# the same three RUNPATH flags as above (elf_check.py refuses a folder of the build machine;
			# upstream's own recipe passes them, tools/packaging/nemochonk/build.py release_flags) and
			# NCX_FLEET_RPATH off: the tree's default puts a DT_RPATH $ORIGIN:$ORIGIN/lib on ncx for the
			# fleet tarball layout, which a release package does not have (build.py turns it off too)
			-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
			-DCMAKE_INSTALL_RPATH='$ORIGIN'
			-DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF
			-DNCX_FLEET_RPATH=OFF
			# the same list as the engine's (CUDAARCHS from make.conf, the ebuild's default otherwise)
			-DCMAKE_CUDA_ARCHITECTURES="${CUDAARCHS:-75;80;86;89;120}"
		)
		cmake_src_configure
		CMAKE_USE_DIR="${S}/engine"
		BUILD_DIR="${nemochonk_build_dir}"
	fi
}

src_compile() {
	# since 0.2.16 llama.cpp's MMQ and the strata_kq library (libstrata_kq.so) left the tree: one engine
	# target for both GPU backends
	cmake_src_compile strata strata-gguf strata-dequant strata-plan

	# the picture reader, its own CMake tree (configured in src_configure); BUILD_DIR goes back to
	# the engine's folder afterwards, src_install reads the binaries from there
	BUILD_DIR="${WORKDIR}/vision-build"
	cmake_src_compile strata-vision
	BUILD_DIR="${CMAKE_USE_DIR}_build"

	# The NemoChonk engine (cuda only, configured in src_configure): the ncx target, shipped under the name
	# strata-nemochonk by src_install
	if use cuda; then
		BUILD_DIR="${WORKDIR}/nemochonk-build"
		cmake_src_compile ncx
		BUILD_DIR="${CMAKE_USE_DIR}_build"
	fi
}

src_install() {
	local app_dir="/usr/$(get_libdir)/${PN}"

	# The application, as upstream's terminal archive ships it (tools/packaging/package_terminal.py):
	# since 0.2.16 the Terminal has its own folder in the checkout, docs/ stays the repository's
	insinto "${app_dir}"
	doins terminal/strata.py terminal/setup.py terminal/requirements.txt terminal/requirements-monitor.txt
	doins -r terminal/strata_cli terminal/strata_control terminal/serve terminal/data
	echo "${PV}" > "${T}/VERSION" || die
	doins "${T}/VERSION"
	insinto "${app_dir}/ref"
	doins terminal/ref/load.py
	insinto "${app_dir}/docs"
	doins docs/MANAGEMENT_PROTOCOL.md docs/TERMINAL_LAUNCH.md
	insinto "${app_dir}/bench/prompts"
	doins -r terminal/bench/prompts/standard-v1
	insinto "${app_dir}/tools"
	doins terminal/tools/*.py
	# the model preparation tools import llama.cpp's vendored gguf-py and HF converter: in the checkout it
	# sits in engine/third_party/strata-gguf-py, and the Terminal archive ships it beside the Terminal's
	# tools under third_party/, which is where tools/_paths.py looks for it at run time
	insinto "${app_dir}/third_party"
	doins -r engine/third_party/strata-gguf-py
	find "${ED}${app_dir}" \( -name 'test_*.py' -o -name '*_test.py' -o -name 'fixtures' \) \
		-exec rm -rf {} + || die
	exeinto "${app_dir}/bin"
	doexe terminal/bin/strata

	# The engine, as a component package in the layout strata_control/engine_component.py expects. Only
	# strata goes in: there is no libstrata_kq.so any more (llama.cpp's MMQ left the tree in 0.2.16)
	local stage="${T}/engine-stage" backend=$(usex cuda cuda hip) arch archs=()
	mkdir -p "${stage}" || die
	cp "${BUILD_DIR}/strata" "${stage}/" || die
	# The picture reader beside it: package_engine.py's wanted() picks strata-vision up from the
	# stage folder and ships it inside the component, which is where the Terminal looks for it
	# (setup.py: <engine folder>/strata-vision). Before the scanelf loop below, so the reader's
	# libraries get their --allow-lib entries like the engine's
	cp "${WORKDIR}/vision-build/bin/strata-vision" "${stage}/" || die
	if use cuda; then
		local cuda_archs="${CUDAARCHS:-75;80;86;89;120}" cudafull="$(cuda_toolkit_version)"
		for arch in ${cuda_archs//;/ }; do
			archs+=( --arch "sm_${arch}" )
		done
		# BUILD.json is not optional for a cuda package: package_engine.py runs check_picture_reader on
		# every one and refuses a reader whose recorded archs do not cover the engine's sm_NN (#3669: such
		# a reader dies with "device kernel image is invalid" on those cards).  The reader is built for
		# exactly CUDAARCHS, so archs and vision_archs are that list.  The Terminal reads them back from
		# the component's BUILD.json (setup.py: engine_archs, reader_archs); cuda and portable are what
		# tools/strata_bench.py reports - portable is false because the engine is built native
		# (STRATA_PORTABLE off; a source package is compiled for the machine it runs on)
		cat > "${stage}/BUILD.json" <<EOF || die
{"version": "${PV}", "source": "gentoo ebuild",
 "archs": "${cuda_archs}", "cuda": "${cudafull}",
 "portable": false, "vision_archs": "${cuda_archs}"}
EOF
	else
		local amdgpu_archs="$(get_amdgpu_flags)"
		for arch in ${amdgpu_archs//;/ }; do
			archs+=( --arch "${arch}" )
		done
	fi
	# The GPU runtime libraries come from the system (see DEPEND), not bundled as upstream does
	local lib
	for lib in $(scanelf -qF '%n#F' "${stage}"/* | tr ',' ' '); do
		archs+=( --allow-lib "${lib}" )
	done
	mkdir -p "${ED}${app_dir}/components/engine" || die
	"${EPYTHON}" tools/packaging/package_engine.py --src "${stage}" --backend "${backend}" --version "${PV}" \
		--out "${ED}${app_dir}/components/engine" --platform linux-x86_64 --build-id "gentoo-${PF}" \
		"${archs[@]}" || die "packaging the engine failed"
	# Stripping would change the files and break the SHA-256 sums in the package manifest
	dostrip -x "${app_dir}/components"

	# The NemoChonk engine, as a shape component (strata_control/shape_engine.py: the folder
	# components/shapes/nemochonk/engine/<package>/).  cuda only, like its build above; the program is ncx
	# under the package's name strata-nemochonk (tools/packaging/nemochonk/build.py cmake_target())
	if use cuda; then
		local nc_stage="${T}/nemochonk-stage" nc_archs="${CUDAARCHS:-75;80;86;89;120}" nc_args=() nc_arch
		mkdir -p "${nc_stage}" || die
		cp "${WORKDIR}/nemochonk-build/ncx" "${nc_stage}/strata-nemochonk" || die
		# The build record beside the program (strata_control/engine_component.py reads BUILD.json, it is
		# optional): the archs and the toolkit, as the Strata engine's record above
		cat > "${nc_stage}/BUILD.json" <<EOF || die
{"version": "${PV}", "source": "gentoo ebuild", "backend": "cuda", "shape": "nemochonk",
 "archs": "${nc_archs}", "cuda": "$(cuda_toolkit_version)"}
EOF
		for nc_arch in ${nc_archs//;/ }; do
			nc_args+=( --arch "sm_${nc_arch}" )
		done
		# the same allow-lib scan as above: the GPU runtime libraries come from the system, not bundled
		for lib in $(scanelf -qF '%n#F' "${nc_stage}"/* | tr ',' ' '); do
			nc_args+=( --allow-lib "${lib}" )
		done
		mkdir -p "${ED}${app_dir}/components/shapes/nemochonk/engine" || die
		"${EPYTHON}" tools/packaging/package_engine.py --src "${nc_stage}" --backend cuda --version "${PV}" \
			--out "${ED}${app_dir}/components/shapes/nemochonk/engine" --platform linux-x86_64 \
			--build-id "gentoo-${PF}" --shape nemochonk --entrypoint strata-nemochonk "${nc_args[@]}" \
			|| die "packaging the NemoChonk engine failed"
		dostrip -x "${app_dir}/components/shapes"
	fi

	dobin "${BUILD_DIR}"/strata-{gguf,dequant,plan}

	sed -e "s|@APP_DIR@|${EPREFIX}${app_dir}|" -e "s|@PYTHON@|${PYTHON}|" \
		"${FILESDIR}/strata-wrapper.sh" > "${T}/strata" || die
	dobin "${T}/strata"

	python_optimize "${ED}${app_dir}"
	einstalldocs
}

pkg_postinst() {
	elog "Start Strata with 'strata launch'. On first use the wrapper links the engine installed"
	elog "by portage into \${XDG_DATA_HOME:-~/.local/share}/strata/components/engine, so no engine"
	elog "is downloaded. Models are still downloaded into your home directory on request."
	elog "Avoid 'strata update': it would download a newer upstream engine next to the system one."
	# The NemoChonk family is a shape engine of its own (components/shapes/nemochonk/), linked by the wrapper
	# like the Strata engine; only on cuda (the ebuild builds that engine for cuda alone)
	use cuda && elog "The NemoChonk family runs on the engine installed by portage as well."
}
