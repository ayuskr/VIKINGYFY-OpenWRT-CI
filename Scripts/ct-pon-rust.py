"""Run in PonWrt after feeds update, before package metadata is indexed for installation."""
from pathlib import Path
import subprocess
import tomllib

feed = Path('feeds/pon_userspace')
old = Path('feeds/packages/lang/rust/rust-package.mk')
modern = Path('include/rust-package.mk')
new_toolchain = modern.is_file()
if new_toolchain:
    for path in ['include/rust-values.mk', 'tools/rust/Makefile', 'package/libs/libstd-rust/Makefile']:
        if not Path(path).is_file():
            raise SystemExit('Incomplete PonWrt Rust toolchain: ' + path)
elif not old.is_file():
    raise SystemExit('Neither PonWrt nor packages feed provides rust-package.mk')
print('PON Rust helper:', modern if new_toolchain else old, flush=True)
subprocess.run(['cargo', '--version'], check=True)

for name in ('airoha-pon-daemons', 'airoha-ponctl'):
    pkg = feed / name
    mk = pkg / 'Makefile'
    text = mk.read_text()
    def replace_once(before, after):
        global text
        if text.count(before) != 1:
            raise SystemExit(f'{mk}: unexpected pinned Makefile near {before!r}')
        text = text.replace(before, after)

    if new_toolchain:
        replace_once('include $(TOPDIR)/feeds/packages/lang/rust/rust-package.mk', 'include $(INCLUDE_DIR)/rust-package.mk')
        replace_once('PKG_BUILD_DEPENDS:=rust/host\n', '')
        replace_once('$(RUST_ARCH_DEPENDS)', '$(RUST_PKG_DEPENDS)')
    src = pkg / 'src'
    lock = tomllib.loads((src / 'Cargo.lock').read_text())
    external = [p for p in lock['package'] if 'source' in p]
    print(f'{name}: {len(external)} external crates', flush=True)
    if external:
        # Keep vendor sources outside the feed scan. Cargo paths in .cargo/config.toml
        # are relative to its parent project, including after Build/Prepare copies it.
        dest = Path('ct-cargo') / name
        dest.mkdir(parents=True, exist_ok=True)
        subprocess.run(['cp', '-a', str(src)+'/.', str(dest)], check=True)
        (dest / '.cargo').mkdir(exist_ok=True)
        with (dest / '.cargo/config.toml').open('w') as out:
            subprocess.run(['cargo', 'vendor', '--locked', '--versioned-dirs', 'vendor'], cwd=dest, stdout=out, check=True)
        anchor = '\t$(CP) ./src/src $(PKG_BUILD_DIR)/\n'
        replace_once(anchor, anchor + f'\t$(CP) $(TOPDIR)/ct-cargo/{name}/.cargo $(TOPDIR)/ct-cargo/{name}/vendor $(PKG_BUILD_DIR)/\n')
    else:
        dest = src
    subprocess.run(['cargo', 'metadata', '--locked', '--offline', '--format-version', '1'], cwd=dest, stdout=subprocess.DEVNULL, check=True)
    mk.write_text(text)
    print(f'{name}: offline dependency resolution OK', flush=True)
