# SPDX-License-Identifier: LicenseRef-MITNC-1.1
# Rights-Reserved: TDM reserved under EU 2019/790 Art. 4(3), subject to LICENSE
# Sourced via BASH_ENV (Codex) and SessionStart hook (Claude Code).
# Uses Bash builtins only so every agent shell command incurs zero fork overhead.

case ${DOS_AGENT:-} in
  claude) _dos_key=${CLAUDE_CODE_SESSION_ID:-} ;;
  codex)  _dos_key=${CODEX_THREAD_ID:-} ;;
  *)      _dos_key=${CLAUDE_CODE_SESSION_ID:-${CODEX_THREAD_ID:-}} ;;
esac

_dos_spaces_dir=${DOS_SPACES_DIR:-/tmp/dos-spaces}
_dos_x11_dir=${DOS_X11_DIR:-/tmp/.X11-unix}

if [[ $_dos_key =~ ^[A-Za-z0-9_.-]{1,64}$ ]]; then
  if [[ -n ${DOS_DISPLAY:-} ]]; then
    if [[ ${DOS_SCREEN:-} != "$_dos_key $DOS_DISPLAY" ]]; then
      export DISPLAY="$DOS_DISPLAY" DOS_SCREEN="$_dos_key $DOS_DISPLAY"
    fi
  elif [[ ${DISPLAY:-} == :99 ]]; then
    unset DISPLAY
  elif [[ -n ${DOS_SCREEN:-} && ${DISPLAY:-} == "${DOS_SCREEN#* }" && ${DOS_SCREEN% *} != "$_dos_key" ]]; then
    # Inherited from an outer agent; isolate nested agent until it opens its own screen
    unset DISPLAY
  fi

  if [[ -z ${DISPLAY:-} && -z ${DOS_DISPLAY:-} && -O "$_dos_spaces_dir" && ! -L "$_dos_spaces_dir" &&
        -r "$_dos_spaces_dir/by-key/$_dos_key" ]] &&
     read -r _dos_disp <"$_dos_spaces_dir/by-key/$_dos_key" &&
     [[ ${DOS_SCREEN:-} != "$_dos_key $_dos_disp" ]] &&
     [[ $_dos_disp =~ ^:1[0-9][0-9]$ && -S "$_dos_x11_dir/X${_dos_disp#:}" ]]; then
    export DISPLAY="$_dos_disp" DOS_SCREEN="$_dos_key $_dos_disp"
  fi
fi

unset _dos_key _dos_disp _dos_spaces_dir _dos_x11_dir
