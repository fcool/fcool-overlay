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
# The engines are each their own CMake project (engine/src/<name>): the Strata engine plus the shape engines
# strata-glimmer (Muse-Glimmer 1.5, new in 0.2.38), strata-inkling (Inkling-2-Mini), strata-ling32
# (Ling-3.2-Air) and strata-nemochonk (NemoChonk-Nano-95B). Every one is an optional build, on by default;
# each is a CUDA build (the tree's own guards need STRATA_ENABLE_CUDA for glimmer / nemochonk), so under
# hip they are simply not built (the cuda block is skipped).
IUSE="+cuda hip +glimmer +inkling +ling32 +nemochonk"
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

# The shape engines below are each a THIRD/C FOURTH CMake tree under engine/src/, built beside the engine and
# the reader, and shipped as a shape component: the Control looks for one under <components>/shapes/<shape>/
# engine/, not beside the Strata engine (strata_control/shape_engine.py: DIR "shapes"). Each is packaged with
# tools/packaging/package_engine.py --shape <shape> --entrypoint <program>. cuda only (the tree's own guards
# need STRATA_ENABLE_CUDA for glimmer / nemochonk; under hip they are left to upstream's untested HIP path):
#   strata-glimmer   engine/src/glimmer    target strata-glimmer   shape glimmer    (Muse-Glimmer 1.5, 0.2.38)
#   strata-inkling   engine/src/inkling2   target strata-inkling   shape inkling2   (Inkling-2-Mini)
#   strata-ling32    engine/src/ling32     target strata-ling32    shape ling32     (Ling-3.2-Air, -DLING32_CUDA=ON)
#   strata-nemochonk engine/src/nemochonk  target ncx              shape nemochonk  (NemoChonk-Nano-95B, shipped as strata-nemochonk)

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

# One shape engine: stage its program under the package's entrypoint name, write the build record, package
# it as the shape's component (strata_control/shape_engine.py layout). Called for each enabled cuda engine.
#   $1 = flag, $2 = shape, $3 = entrypoint (program name in the package), $4 = full path of the built binary
_pkg_shape() {
	use cuda && use "$1" || return 0
	local shape="$2" entry="$3" binpath="$4"
	local stage="${T}/${shape}-stage" archs_csv="${CUDAARCHS:-75;80;86;89;120}"
	mkdir -p "${stage}" || die
	cp "${binpath}" "${stage}/${entry}" || die
	# The build record beside the program (strata_control/engine_component.py reads BUILD.json, optional):
	# the archs and the toolkit, as the Strata engine's record
	cat > "${stage}/BUILD.json" <<EOF || die
{"version": "${PV}", "source": "gentoo ebuild", "backend": "cuda", "shape": "${shape}",
  "archs": "${archs_csv}", "cuda": "$(cuda_toolkit_version)"}
EOF
	local arch a lib args=()
	for arch in ${archs_csv//;/ }; do
		args+=( --arch "sm_${arch}" )
	done
	# the same allow-lib scan as the Strata engine: the GPU runtime libraries come from the system, not bundled
	for lib in $(scanelf -qF '%n#F' "${stage}"/* | tr ',' ' '); do
		args+=( --allow-lib "${lib}" )
	done
	mkdir -p "${ED}${app_dir}/components/shapes/${shape}/engine" || die
	"${EPYTHON}" tools/packaging/package_engine.py --src "${stage}" --backend cuda --version "${PV}" \
		--out "${ED}${app_dir}/components/shapes/${shape}/engine" --platform linux-x86_64 \
		--build-id "gentoo-${PF}" --shape "${shape}" --entrypoint "${entry}" "${args[@]}" \
		|| die "packaging the ${shape} engine failed"
	dostrip -x "${app_dir}/components/shapes/${shape}"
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
	# with the engine's architectures, so the one program reads pictures on the GPU (--gpu) and on the
	# CPU; hip: only the plain portable CPU reader (the tree's own default) - no HIP runtime is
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

	# The shape engines, each its own CMake tree under engine/src/ (see the note at the top). cuda only;
	# the same three RUNPATH flags as above (elf_check.py refuses a folder of the build machine) and the
	# engine's CUDA architectures. Each is configured into its own build dir and restored afterwards.
	local bdir="${BUILD_DIR}"

	if use cuda && use glimmer; then
		CMAKE_USE_DIR="${S}/engine/src/glimmer"
		BUILD_DIR="${WORKDIR}/glimmer-build"
		mycmakeargs=(
			-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
			-DCMAKE_INSTALL_RPATH='$ORIGIN'
			-DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF
			-DSTRATA_BUILD_TESTS=OFF
			-DCMAKE_CUDA_ARCHITECTURES="${CUDAARCHS:-75;80;86;89;120}"
		)
		cmake_src_configure
	fi

	if use cuda && use inkling; then
		CMAKE_USE_DIR="${S}/engine/src/inkling2"
		BUILD_DIR="${WORKDIR}/inkling-build"
		mycmakeargs=(
			-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
			-DCMAKE_INSTALL_RPATH='$ORIGIN'
			-DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF
			-DSTRATA_BUILD_TESTS=OFF
			# the tree reads the archs from CMAKE_CUDA_ARCHITECTURES when STRATA_INK_CUDA_ARCHS is unset
			-DCMAKE_CUDA_ARCHITECTURES="${CUDAARCHS:-75;80;86;89;120}"
		)
		cmake_src_configure
	fi

	if use cuda && use ling32; then
		CMAKE_USE_DIR="${S}/engine/src/ling32"
		BUILD_DIR="${WORKDIR}/ling32-build"
		mycmakeargs=(
			-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
			-DCMAKE_INSTALL_RPATH='$ORIGIN'
			-DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF
			-DSTRATA_BUILD_TESTS=OFF
			# upstream's own recipe (tools/packaging/ling32/build_linux.sh): the CUDA engine and its
			# kernels, the bundled zstd decoder, the engine's architectures
			-DLING32_CUDA=ON
			-DLING32_VENDORED_ZSTD=ON
			"-DLING32_CUDA_ARCH=${CUDAARCHS:-75;80;86;89;120}"
		)
		cmake_src_configure
	fi

	if use cuda && use nemochonk; then
		CMAKE_USE_DIR="${S}/engine/src/nemochonk"
		BUILD_DIR="${WORKDIR}/nemochonk-build"
		mycmakeargs=(
			-DCMAKE_BUILD_WITH_INSTALL_RPATH=ON
			-DCMAKE_INSTALL_RPATH='$ORIGIN'
			-DCMAKE_INSTALL_RPATH_USE_LINK_PATH=OFF
			# the tree's default puts a DT_RPATH $ORIGIN:$ORIGIN/lib on ncx for the fleet tarball layout,
			# which a release package does not have (upstream's build.py turns it off too)
			-DNCX_FLEET_RPATH=OFF
			-DCMAKE_CUDA_ARCHITECTURES="${CUDAARCHS:-75;80;86;89;120}"
		)
		cmake_src_configure
	fi

	CMAKE_USE_DIR="${S}/engine"
	BUILD_DIR="${bdir}"
}

src_compile() {
	# since 0.2.16 llama.cpp's MMQ and the strata_kq library (libstrata_kq.so) left the tree: one engine
	# target for both GPU backends. The picture reader and shape engines are independent CMake trees,
	# so build them concurrently instead of serializing their compilation.
	local -a build_dirs=(
		"${BUILD_DIR}"
		"${WORKDIR}/vision-build"
	)
	local -a build_targets=(
		"strata strata-gguf strata-dequant strata-plan"
		"strata-vision"
	)
	if use cuda && use glimmer; then
		build_dirs+=("${WORKDIR}/glimmer-build")
		build_targets+=("strata-glimmer")
	fi
	if use cuda && use inkling; then
		build_dirs+=("${WORKDIR}/inkling-build")
		build_targets+=("strata-inkling")
	fi
	if use cuda && use ling32; then
		build_dirs+=("${WORKDIR}/ling32-build")
		build_targets+=("strata-ling32")
	fi
	if use cuda && use nemochonk; then
		build_dirs+=("${WORKDIR}/nemochonk-build")
		build_targets+=("ncx")
	fi

	# Do not let every Ninja queue use the full MAKEOPTS budget. Divide that budget
	# between the projects; when it is smaller than the project count, use batches
	# of one-job builds. This keeps the number of active compile jobs bounded.
	local total_jobs
	total_jobs=$(get_makeopts_jobs "$(get_nproc)")
	(( total_jobs > 0 )) || total_jobs=1
	local project_count=${#build_targets[@]}
	local loadavg
	loadavg=$(get_makeopts_loadavg 0)
	local failed=0 batch_start=0

	while (( batch_start < project_count )); do
		local batch_size=$(( project_count - batch_start ))
		if (( batch_size > total_jobs )); then
			batch_size=${total_jobs}
		fi
		local -a pids=() names=()
		local i index project_jobs
		for (( i = 0; i < batch_size; i++ )); do
			index=$(( batch_start + i ))
			if (( total_jobs >= project_count )); then
				project_jobs=$(( total_jobs / project_count ))
				if (( index < total_jobs % project_count )); then
					(( project_jobs++ ))
				fi
			else
				project_jobs=1
			fi
			(
				BUILD_DIR="${build_dirs[index]}"
				MAKEOPTS="-j${project_jobs}"
				NINJAOPTS="-l${loadavg} -j${project_jobs}"
				# Run in the build directory directly: cmake_src_compile's fatal
				# error paths can signal the master shell. nonfatal eninja/emake
				# returns failures to wait for aggregation.
				if [[ ${CMAKE_MAKEFILE_GENERATOR} == ninja ]]; then
					[[ -e ${BUILD_DIR}/build.ninja ]] || {
						echo "build.ninja not found in ${BUILD_DIR}" >&2
						exit 1
					}
					cd "${BUILD_DIR}" || exit 1
					if [[ ${CMAKE_VERBOSE} == OFF ]]; then
						NINJA_VERBOSE=OFF
					fi
					nonfatal eninja ${build_targets[index]}
				elif [[ ${CMAKE_MAKEFILE_GENERATOR} == emake ]]; then
					[[ -e ${BUILD_DIR}/Makefile ]] || {
						echo "Makefile not found in ${BUILD_DIR}" >&2
						exit 1
					}
					cd "${BUILD_DIR}" || exit 1
					if [[ ${CMAKE_VERBOSE} == OFF ]]; then
						nonfatal emake ${build_targets[index]}
					else
						nonfatal emake VERBOSE=1 ${build_targets[index]}
					fi
				else
					echo "unsupported CMake generator: ${CMAKE_MAKEFILE_GENERATOR}" >&2
					exit 1
				fi
			) &
			pids+=("$!")
			names+=("${build_targets[index]}")
		done

		# Wait for every job in the batch, including after a failure, so no error is lost.
		for (( i = 0; i < batch_size; i++ )); do
			if ! wait "${pids[i]}"; then
				ewarn "parallel build of ${names[i]} failed"
				failed=1
			fi
		done
		(( batch_start += batch_size ))
	done

	(( failed == 0 )) || die "one or more Strata CMake builds failed"
}

src_install() {
	app_dir="/usr/$(get_libdir)/${PN}"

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

	# The shape engines, each as its own component package under components/shapes/<shape>/engine/
	# (strata_control/shape_engine.py). cuda only (see _pkg_shape); the program is shipped under its
	# component's name (exe_name: strata-glimmer / strata-inkling / strata-ling32 / strata-nemochonk)
	_pkg_shape glimmer   glimmer    strata-glimmer    "${WORKDIR}/glimmer-build/strata-glimmer"
	_pkg_shape inkling   inkling2   strata-inkling    "${WORKDIR}/inkling-build/strata-inkling"
	_pkg_shape ling32    ling32     strata-ling32     "${WORKDIR}/ling32-build/strata-ling32"
	# NemoChonk's program is the ncx target, shipped under the package's name strata-nemochonk
	# (tools/packaging/nemochonk/build.py cmake_target())
	_pkg_shape nemochonk nemochonk  strata-nemochonk  "${WORKDIR}/nemochonk-build/ncx"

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
	# The shape engines (Muse-Glimmer, Inkling-2-Mini, Ling-3.2-Air, NemoChonk) are linked by the wrapper
	# like the Strata engine (components/shapes/<shape>/); only on cuda (each is a cuda build)
	local shapes=()
	use glimmer   && shapes+=( "Muse-Glimmer (strata-glimmer)" )
	use inkling   && shapes+=( "Inkling-2-Mini (strata-inkling)" )
	use ling32    && shapes+=( "Ling-3.2-Air (strata-ling32)" )
	use nemochonk && shapes+=( "NemoChonk (strata-nemochonk)" )
	if [[ -n ${shapes[*]} ]]; then
		elog "The shape engines ${shapes[*]} run on the engines installed by portage as well."
	fi
}
