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

# Add user shims & DOS binaries cleanly
case ":$PATH:" in
  *":$HOME/.local/bin:"*) ;;
  *) export PATH="$HOME/.local/bin:$PATH" ;;
esac
if [ -d "$HOME/.local/share/mise/shims" ]; then
  case ":$PATH:" in
    *":$HOME/.local/share/mise/shims:"*) ;;
    *) export PATH="$HOME/.local/share/mise/shims:$PATH" ;;
  esac
fi
