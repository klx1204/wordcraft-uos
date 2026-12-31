#!/bin/sh
# UOS 20 post-install/post-remove: refresh the desktop, MIME and icon caches and restart
# dde-launcher after install/upgrade so the menu picks up the entry. No ArtCraft apt repository
# is added: its packages require glibc 2.35, newer than UOS 20's 2.28.
if [ -n "${DPKG_ROOT:-}" ] && [ "$DPKG_ROOT" != / ]; then
    exit 0
fi
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q /usr/share/applications >/dev/null 2>&1 || true
fi
if command -v update-mime-database >/dev/null 2>&1; then
    update-mime-database /usr/share/mime >/dev/null 2>&1 || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
    rm -f /usr/share/icons/hicolor/.icon-theme.cache
    gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 ||
        rm -f /usr/share/icons/hicolor/.icon-theme.cache
fi
case "${1:-}" in
    configure)
        if command -v pkill >/dev/null 2>&1; then
            pkill -x dde-launcher >/dev/null 2>&1 || true
        fi
        ;;
esac
exit 0
