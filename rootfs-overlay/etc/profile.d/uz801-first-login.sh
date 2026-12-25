# Guide at the first login (PAM forces the password change before that). uz801-start removes the marker.
# The question about programs comes back until uz801-bundles removes itself after a choice.
if [ -n "${PS1:-}" ] && [ -t 0 ] && [ "$(id -un)" = user ]; then
    if [ -f "$HOME/.uz801-welcome" ]; then uz801-start || true
    elif [ -x /usr/local/bin/uz801-bundles ]; then uz801-bundles || true; fi
fi
