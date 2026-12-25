%bcond_without desktop

%{!?pkg_version:%define pkg_version 1.0.0}
%{!?pkg_release:%define pkg_release 1}
%{!?bundle_dir:%define bundle_dir %{_sourcedir}/bundle}
%{!?repo_root:%define repo_root %{_sourcedir}/repo}

%global debug_package %{nil}
%define __strip /bin/true
%define __brp_strip %{nil}
%define __brp_strip_comment_note %{nil}
%define __brp_strip_static_archive %{nil}
%define __brp_check_rpaths %{nil}
%global __requires_exclude ^lib(flutter_linux_gtk|app)\\.so.*$
%global __provides_exclude_from ^%{_libdir}/rehlsw/lib/.*$

Name:           rehlsw
Version:        %{pkg_version}
Release:        %{pkg_release}
Summary:        Game server browser, LAN scanner, and RCON console
License:        AGPL-3.0-or-later
URL:            https://github.com/triple030/reHLSW

Requires:       gtk3
Requires:       libepoxy
Requires:       xz-libs
Requires:       libstdc++
Requires:       xdg-utils

%description
reHLSW is a desktop game server browser, LAN scanner, and RCON administration
tool for classic and modern multiplayer games.

%prep
# Prebuilt artifacts are staged by tools/package_linux_rpm.sh.

%build
# Prebuilt artifacts require no compilation step here.

%install
rm -rf %{buildroot}

%if %{with desktop}
install -d %{buildroot}%{_libdir}/rehlsw
install -d %{buildroot}%{_bindir}
install -d %{buildroot}%{_datadir}/applications
install -d %{buildroot}%{_datadir}/metainfo
install -d %{buildroot}%{_datadir}/rehlsw
install -d %{buildroot}%{_mandir}/man1
install -d %{buildroot}%{_datadir}/doc/rehlsw

cp -a %{bundle_dir}/. %{buildroot}%{_libdir}/rehlsw/
rm -f %{buildroot}%{_libdir}/rehlsw/native_assets.json %{buildroot}%{_libdir}/rehlsw/lib/native_assets.json
rm -rf %{buildroot}%{_libdir}/rehlsw/data/user
chmod 0755 %{buildroot}%{_libdir}/rehlsw/rehlsw
printf 'package=rpm\nversion=%{version}\n' > %{buildroot}%{_libdir}/rehlsw/.packaged
chmod 0644 %{buildroot}%{_libdir}/rehlsw/.packaged
printf 'package=rpm\n' > %{buildroot}%{_datadir}/rehlsw/packaged
chmod 0644 %{buildroot}%{_datadir}/rehlsw/packaged

ln -s %{_libdir}/rehlsw/rehlsw %{buildroot}%{_bindir}/rehlsw

install -m 0644 %{repo_root}/packaging/linux/rehlsw.desktop \
  %{buildroot}%{_datadir}/applications/io.github.triple030.reHLSW.desktop
install -m 0644 %{repo_root}/packaging/linux/io.github.triple030.reHLSW.metainfo.xml \
  %{buildroot}%{_datadir}/metainfo/io.github.triple030.reHLSW.metainfo.xml

for sz in 16 22 24 32 48 64 128 256; do
  if [ -f "%{repo_root}/assets/icons/app-icon-${sz}.png" ]; then
    install -d "%{buildroot}%{_datadir}/icons/hicolor/${sz}x${sz}/apps"
    install -m 0644 "%{repo_root}/assets/icons/app-icon-${sz}.png" \
      "%{buildroot}%{_datadir}/icons/hicolor/${sz}x${sz}/apps/rehlsw.png"
  fi
done
if [ -f "%{repo_root}/assets/icons/logo.svg" ]; then
  install -d "%{buildroot}%{_datadir}/icons/hicolor/scalable/apps"
  install -m 0644 "%{repo_root}/assets/icons/logo.svg" \
    "%{buildroot}%{_datadir}/icons/hicolor/scalable/apps/rehlsw.svg"
fi

gzip -n -9 -c %{repo_root}/packaging/linux/rehlsw.1 > %{buildroot}%{_mandir}/man1/rehlsw.1.gz
chmod 0644 %{buildroot}%{_mandir}/man1/rehlsw.1.gz

install -m 0644 %{repo_root}/LICENSE.txt %{buildroot}%{_datadir}/doc/rehlsw/LICENSE.txt
if [ -f %{repo_root}/LICENSES/THIRD-PARTY-NOTICES.md ]; then
  install -m 0644 %{repo_root}/LICENSES/THIRD-PARTY-NOTICES.md \
    %{buildroot}%{_datadir}/doc/rehlsw/THIRD-PARTY-NOTICES.md
fi
%endif

%if %{with desktop}
%post
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q %{_datadir}/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f %{_datadir}/icons/hicolor || true
fi

%postun
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q %{_datadir}/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f %{_datadir}/icons/hicolor || true
fi

%files
%defattr(-,root,root,-)
%{_bindir}/rehlsw
%{_libdir}/rehlsw
%{_datadir}/applications/io.github.triple030.reHLSW.desktop
%{_datadir}/metainfo/io.github.triple030.reHLSW.metainfo.xml
%{_datadir}/icons/hicolor/*/apps/rehlsw.*
%{_mandir}/man1/rehlsw.1*
%{_datadir}/rehlsw/packaged
%{_datadir}/doc/rehlsw
%endif

%changelog
* Thu Dec 24 2026 triple <rehlsw@proton.me> - 1.0.0-1
- Initial RPM packaging for rehlsw
