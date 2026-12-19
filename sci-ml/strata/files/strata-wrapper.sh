#!/bin/sh
# Gentoo wrapper for the Strata terminal.
#
# Strata looks for its engine only in the per-user component folder and would otherwise download one.
# This wrapper links the engine packages installed by portage into that folder (and drops links to
# packages that were uninstalled since), then hands over to upstream's launcher.
APP_DIR="@APP_DIR@"

components="${STRATA_COMPONENTS_DIR:-${XDG_DATA_HOME:-${HOME}/.local/share}/strata/components}"
engines="${components}/engine"

# Every place the Control looks for an engine package: the Strata engine (components/engine/) and the model
# shapes (components/shapes/<shape>/engine/, strata_control/shape_engine.py).  Links to a package that was
# uninstalled since are dropped in both, then the installed ones are linked in both.
for folder in "${engines}" "${components}"/shapes/*/engine; do
	for link in "${folder}"/*; do
		[ -L "${link}" ] || continue
		case $(readlink "${link}") in
			"${APP_DIR}"/*) [ -e "${link}" ] || rm -f "${link}" ;;
		esac
	done
done

if mkdir -p "${engines}" 2>/dev/null; then
	for pkg in "${APP_DIR}"/components/engine/*/; do
		[ -d "${pkg}" ] || continue
		name=$(basename "${pkg}")
		[ -e "${engines}/${name}" ] || ln -s "${pkg%/}" "${engines}/${name}"
	done
fi
for shape_dir in "${APP_DIR}"/components/shapes/*/engine/; do
	[ -d "${shape_dir}" ] || continue
	shape="${shape_dir#${APP_DIR}/components/shapes/}"
	shape="${shape%/engine/}"
	mkdir -p "${components}/shapes/${shape}/engine" || continue
	for pkg in "${shape_dir}"*/; do
		[ -d "${pkg}" ] || continue
		name=$(basename "${pkg}")
		[ -e "${components}/shapes/${shape}/engine/${name}" ] || ln -s "${pkg%/}" "${components}/shapes/${shape}/engine/${name}"
	done
done

STRATA_PYTHON="${STRATA_PYTHON:-@PYTHON@}"
export STRATA_PYTHON

exec "${APP_DIR}/bin/strata" "$@"
