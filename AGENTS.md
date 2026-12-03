# Notes for agents working on this overlay

This is the personal `fcool` overlay (`/var/db/repos/fcool-overlay`).
Conventions below are the ones this repo follows; please keep it that way.

## Ebuild naming

`<category>/<package>/<PN>-<PV>[-rN].ebuild`

- First ebuild of an upstream release: **no revision suffix**
  (`dabri-2.3.0.ebuild`, not `dabri-2.3.0-r1.ebuild`).
- Add `-rN` only when the *ebuild itself* changes for an upstream version that
  has already been released, e.g. changed build flags, changed dependency
  constraints, or a different vendored payload
  (`dabri-2.2.2.ebuild` → `dabri-2.2.2-r1.ebuild` when the whisper link flags
  were fixed).
- `${PV}` never contains the revision, so `SRC_URI` / vendor tarball names are
  revision-independent.

## Vendored Go dependencies

Go packages here do not rely on the network at build time: the dependencies are
vendored with `go mod vendor` and shipped as a tarball from
`https://digital-competence.de/fcool-overlay/`. The ebuild references it
unconditionally, so the tarball has to exist *before* the package can be built:

```
SRC_URI="https://github.com/AshBuk/${PN}/archive/v${PV}.tar.gz -> ${PN}-${PV}.tar.gz"
SRC_URI+=" https://digital-competence.de/fcool-overlay/${PN}-${PV}-vendor.tar.xz"
```

Recipe for a new release:

1. Write the ebuild first, `SRC_URI` already pointing at the not-yet-existing
   vendor tarball.
2. Let portage fetch and unpack the release sources
   (expect the vendor download to fail / be missing at this point):

   ```bash
   ebuild /var/db/repos/fcool-overlay/app-accessibility/dabri/dabri-2.3.0.ebuild prepare
   ```

3. Vendor the dependencies inside the portage work directory, keeping the
   `SRC_DIR` name (`<PN>-<PV>`) as top level directory so that unpacking the
   archive merges the `vendor/` tree into the source tree:

   ```bash
   PN=dabri
   PV=2.3.0
   WD=$PN-$PV
   TARGET=digco010@digital-competence.de:htdocs/fcool-overlay/

   cd /var/tmp/portage/app-accessibility/$WD/work/$WD
   go mod vendor
   cd ..
   tar --create --auto-compress --file $PN-$PV-vendor.tar.xz $WD/vendor
   scp $PN-$PV-vendor.tar.xz $TARGET
   ```

   Node based packages take the same route with `npm ci` and
   `$PN-$PV-node_modules.tar.xz` (top level `$WD/node_modules`).

4. Refresh the package `Manifest`. With `repoman` unavailable, compute the
   `BLAKE2B`/`SHA512` of every `DIST` file and of the ebuild manually:

   ```bash
   printf 'DIST %s %s BLAKE2B %s SHA512 %s\n' \
     "$(basename "$f")" "$(stat -c%s "$f")" \
     "$(b2sum "$f" | cut -d' ' -f1)" "$(sha512sum "$f" | cut -d' ' -f1)"
   ```

   Keep `DIST` and `EBUILD` blocks sorted by filename.
5. Verify the whole flow: `ebuild <pkg>.ebuild prepare` must fetch and verify
   all `DIST` checksums, `ebuild <pkg>.ebuild compile` proves it builds against
   the installed dependency versions.

## Bumping the distribution kernel

`sys-kernel/tuxedo-kernel` is the main tree's `sys-kernel/gentoo-kernel` plus
TUX's own delta, and `virtual/dist-kernel` shadows the main-tree virtual so the
provider is ours. Bump **both together**, never the kernel alone.

1. Read the upstream delta first, it is the smallest thing to copy:

   ```bash
   cd /var/db/repos/gentoo/sys-kernel/gentoo-kernel
   diff -u gentoo-kernel-<old>.ebuild gentoo-kernel-<new>.ebuild
   ```

   Expect only header variables to move: `PATCHSET`, `CONFIG_VER`,
   `SHA256SUM_DATE`, `DEBIAN_COMMIT`. Whatever the main tree says for those,
   ours says too - including an unchanged `PATCHSET`, which Gentoo keeps as
   long as its downstream delta did not grow.
2. Apply that diff to our previous `<PN>-<PV>.ebuild` and change only the
   `TUX_` lines plus the bits that make the ebuild ours (`DESCRIPTION`,
   `KEYWORDS="~amd64"`, the provider `RDEPEND`, `-tuxedo-dist`, the config
   merge). Everything below `src_unpack()` is inherited verbatim - do not
   rewrite it.
3. TUX side: the newest `debian/<release>-1+tuxN` tag of
   `gitlab.com/tuxedocomputers/development/packages/linux`, taking
   `debian/patches-txos/` in its `series` order plus `debian/config/amd64/config.txos`.
   When TUX has not tagged the new release yet, pin the newest tag instead of
   deriving the ref from `${PV}` and say so in the DELTA comment. Check the
   pin still applies before trusting it: neither the kernel.org delta nor the
   new patchset may touch the patched files.

   ```bash
   xz -dc patch-<new>.xz                 | grep -cE 'drm_vblank\.c|intel_rc6\.c'
   tar -xJf linux-gentoo-patches-<new>.tar.xz -O | grep -cE 'drm_vblank|intel_rc6'
   ```

   A byte-identical changeset across two tags is normal: compare the
   `BLAKE2B`/`SHA512` against the `DIST` lines already in our Manifest.
4. Keep `${PV}` the plain upstream release: `_pN` belongs to `PATCHSET` only.
   With `_pN` in `${PV}`, `~sys-kernel/tuxedo-kernel-${PV}` in the virtual has
   no ebuild to match, the `||` group falls through to the main tree, and the
   `!sys-kernel/gentoo-kernel:${SLOT}` guard turns the whole install into a
   soft block.
5. `virtual/dist-kernel`: copy the main-tree ebuild, put tuxedo **first** in
   the `||` group - portage takes the first alternative it has an ebuild for,
   and the main tree has the other four.
6. Distfile names carry provenance, not `${PV}`: `tuxedo-7.3.5-0001.patch` is
   the rc6 quirk as tagged for 7.3.5 and one fetch feeds every release that
   pins it. Never reuse a bare `tuxedo-0001.patch` across series - in the 7.2
   series that name is the backlight quirk.
7. Verify as in the recipe above: refresh the `Manifest` with manual
   `BLAKE2B`/`SHA512`, then `ebuild <pkg>.ebuild prepare` must fetch and
   verify every `DIST` digest and apply all patches, `eapply` output is in the
   build log. Spot-check the result (`CONFIG_HZ_1000=y`,
   `CONFIG_SURFACE_AGGREGATOR_HUB=m` from the txos fragment, the patched lines
   at their source offsets) before emerging. If `${DISTDIR}` is the read-only
   NFS share or `${PORT_WORKDIR}` is owned by a running root build, override
   both to a writable directory for this run.

## Linking against packaged C/C++ dependencies

Go with `CGO_ENABLED=1` needs both the headers and the shared libraries of the
C++ dependency, and the runtime loader has to find them. whisper-cpp
(`app-accessibility/whisper-cpp` in guru) installs into its own directories
`${EPREFIX}/usr/include/whisper.cpp` and
`${EPREFIX}/usr/$(get_libdir)/whisper.cpp`, and the resulting sonames are
versioned (`libwhisper.so.1`, `libggml.so.0`). Point both `-L` and `-Wl,-rpath,`
there; an rpath to a directory that nothing installs into yields a binary that
dies with "error while loading shared libraries".
