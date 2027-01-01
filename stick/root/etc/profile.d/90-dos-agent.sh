# Agent-first non-interactive shell environment: zero pagers, zero prompts, zero token-wasting banners
export PAGER=cat
export MANPAGER=cat
export GIT_PAGER=cat
export SYSTEMD_PAGER=cat
export GIT_TERMINAL_PROMPT=0
export BASH_ENV=/usr/local/lib/dos/agent-shell.sh
export NPM_CONFIG_UPDATE_NOTIFIER=false
export NPM_CONFIG_FUND=false
export NPM_CONFIG_AUDIT=false
export PIP_DISABLE_PIP_VERSION_CHECK=1
export DO_NOT_TRACK=1
export HOMEBREW_NO_AUTO_UPDATE=1
export PLAYWRIGHT_SKIP_BROWSER_GC=1
export UV_LINK_MODE=copy
export NPM_CONFIG_PREFIX="$HOME/.local/share/npm-global"

# Add user shims, npm-global, & DOS binaries cleanly
for _dos_bin in "$HOME/.local/bin" "$HOME/.local/share/npm-global/bin" "$HOME/.local/share/mise/shims"; do
  if [ -d "$_dos_bin" ] || [ "$_dos_bin" = "$HOME/.local/bin" ] || [ "$_dos_bin" = "$HOME/.local/share/npm-global/bin" ]; then
    case ":$PATH:" in
      *":$_dos_bin:"*) ;;
      *) export PATH="$_dos_bin:$PATH" ;;
    esac
  fi
done
unset _dos_bin
