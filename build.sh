#!/bin/sh -ex
FILESDIR="$PWD/files"
PATCHDIR="$PWD/patches"
WORKSPACE="$PWD/workspace"
PROJECTDIR="$PWD/project"

PREFIX="$WORKSPACE/prefix"
TARGET=aarch64-none-elf
NPROC=8

export DEVKITPRO="$WORKSPACE/devkitpro"
export PATH="$DEVKITPRO/tools/bin:$PREFIX/bin:$PATH"

dkpr_make_ramdisk() {
	mkdir -p workspace
	mount -t tmpfs -o size=24G workspace workspace
	touch "$WORKSPACE/make-ramdisk"
}

dkpr_patch() {
	[ -f "$WORKSPACE/patched-$1" ] || patch -p1 -d "$WORKSPACE/$1" -i "$PATCHDIR/$1.patch"
	touch "$WORKSPACE/patched-$1"
}

dkpr_build_newlib() {
	VERSION=4.6.0.20260123
	mkdir -p "$WORKSPACE/build-newlib"
	cd "$WORKSPACE"
	[ -f "$WORKSPACE/newlib-$VERSION.tar.gz" ] || wget ftp://sourceware.org/pub/newlib/newlib-$VERSION.tar.gz
	[ -d "$WORKSPACE/newlib-$VERSION" ] || tar -xvzf newlib-$VERSION.tar.gz
	dkpr_patch "newlib-$VERSION"
	cd "$WORKSPACE/build-newlib"
	[ -f "$WORKSPACE/build-newlib/Makefile" ] || "$WORKSPACE/newlib-$VERSION/configure" \
		--target=$TARGET --prefix=$PREFIX \
		--disable-newlib-supplied-syscalls \
		--enable-newlib-mb \
		--disable-newlib-wide-orient \
		--enable-newlib-register-fini
	# needed because ?
	touch "$WORKSPACE/newlib-$VERSION/libgloss/libsysbase/dummy.c"
	gmake -j$NPROC
	gmake install
	touch "$WORKSPACE/lock-build-newlib"
}

dkpr_build_binutils() {
	VERSION=2.46.0
	mkdir -p "$WORKSPACE/build-binutils"
	cd "$WORKSPACE"
	[ -f "$WORKSPACE/binutils-$VERSION.tar.xz" ] || wget https://ftp.gnu.org/gnu/binutils/binutils-$VERSION.tar.xz
	[ -d "$WORKSPACE/binutils-$VERSION" ] || tar -xvzf binutils-$VERSION.tar.xz
	dkpr_patch "binutils-$VERSION"
	cd "$WORKSPACE/build-binutils"
	[ -f "$WORKSPACE/build-binutils/Makefile" ] || "$WORKSPACE/binutils-$VERSION/configure" \
		--target=$TARGET --prefix=$PREFIX \
		--disable-nls --disable-werror \
		--disable-shared --disable-debug \
		--enable-lto --enable-plugins \
		--enable-poison-system-directories
	gmake -j$NPROC
	gmake install
	touch "$WORKSPACE/lock-build-binutils"
}

dkpr_build_gcc_stage1() {
	VERSION=16.1.0
	mkdir -p "$WORKSPACE/build-gcc"
	cd "$WORKSPACE"
	[ -f "$WORKSPACE/gcc-$VERSION.tar.xz" ] || wget https://ftp.gnu.org/gnu/gcc/gcc-$VERSION/gcc-$VERSION.tar.xz
	[ -d "$WORKSPACE/gcc-$VERSION" ] || tar -xvzf gcc-$VERSION.tar.xz
	dkpr_patch "gcc-$VERSION"
	cd "$WORKSPACE/build-gcc"
	[ -f "$WORKSPACE/build-gcc/Makefile" ] || "$WORKSPACE/gcc-$VERSION/configure" \
		--target=$TARGET --prefix=$PREFIX --with-march=armv8 \
		--disable-nls --enable-languages=c,c++,lto \
		--enable-lto --enable-multilib --disable-bootstrap --with-newlib=yes \
		--enable-poison-system-directories \
		--enable-threads=posix --disable-win32-registry --disable-debug \
		--disable-libmudflap --disable-libssp --disable-libgomp \
		--with-native-system-header-dir=/include \
		--with-gnu-as --with-gnu-ld --with-gcc \
		--enable-cxx-flags='-ffunction-sections' \
		--disable-libstdcxx-pch --enable-libstdcxx-time=yes \
		--enable-libstdcxx-filesystem-ts \
		--with-sysroot=$PREFIX/target \
		--disable-tm-clone-registry \
		--disable-__cxa_atexit
	gmake all-gcc -j$NPROC
	gmake install-gcc
	touch "$WORKSPACE/lock-build-gcc-stage1"
}

dkpr_build_gcc_stage2() {
	cd "$WORKSPACE/build-gcc"
	gmake all-target-libgcc -j$NPROC
	gmake all-target-libstdc++-v3
	gmake install-target-libgcc
	gmake install-target-libstdc++-v3
	touch "$WORKSPACE/lock-build-gcc-stage2"
}

dkpr_make_fakeroot() {
	mkdir -p "$DEVKITPRO/tools/bin"
	mkdir -p "$DEVKITPRO/portlibs"
	mkdir -p "$DEVKITPRO/devkitA64"
	[ -s "$DEVKITPRO/devkitA64/bin" ] || ln -s "$PREFIX/bin" "$DEVKITPRO/devkitA64/bin"
	cp -v "$FILESDIR/base_rules" "$DEVKITPRO/devkitA64/"
	cp -v "$FILESDIR/base_tools" "$DEVKITPRO/devkitA64/"
	[ -f "$DEVKITPRO/tools/bin/bin2s" ] || cc -DPACKAGE_STRING="\"DevkitPro\"" "$FILESDIR/bin2s.c" -o "$DEVKITPRO/tools/bin/bin2s"
	touch "$WORKSPACE/lock-make-fakeroot"
}

dkpr_build_libnx() {
	[ -d "$WORKSPACE/libnx" ] || git clone --depth=1 https://github.com/switchbrew/libnx "$WORKSPACE/libnx"
	cd "$WORKSPACE/libnx"
	gmake -j$NPROC
	gmake install
	touch "$WORKSPACE/lock-build-libnx"
}

dkpr_build_switch_tools() {
	[ -d "$WORKSPACE/switch-tools" ] || git clone --depth=1 https://github.com/switchbrew/switch-tools "$WORKSPACE/switch-tools"
	cd "$WORKSPACE/switch-tools"
	./autogen.sh
	[ -f "$WORKSPACE/build-switch-tools/Makefile" ] || "$WORKSPACE/switch-tools/configure" \
		--prefix="$PREFIX"
	gmake -j$NPROC
	gmake install
	mv "$PREFIX/bin/build_pfs0" "$DEVKITPRO/tools/bin/"
	mv "$PREFIX/bin/build_romfs" "$DEVKITPRO/tools/bin/"
	mv "$PREFIX/bin/elf2kip" "$DEVKITPRO/tools/bin/"
	mv "$PREFIX/bin/elf2nro" "$DEVKITPRO/tools/bin/"
	mv "$PREFIX/bin/elf2nso" "$DEVKITPRO/tools/bin/"
	mv "$PREFIX/bin/nacptool" "$DEVKITPRO/tools/bin/"
	mv "$PREFIX/bin/npdmtool" "$DEVKITPRO/tools/bin/"
	mv "$PREFIX/bin/nxlink" "$DEVKITPRO/tools/bin/"
	touch "$WORKSPACE/lock-build-switch-tools"
}

dkpr_build_dekotools() {
	[ -d "$WORKSPACE/dekotools" ] || git clone --depth=1 https://github.com/devkitPro/dekotools "$WORKSPACE/dekotools"
	cd "$WORKSPACE/dekotools"
	[ -d "$WORKSPACE/build-dekotools" ] || meson setup "$WORKSPACE/build-dekotools"
	cd "$WORKSPACE/build-dekotools" && meson compile
	cp "$WORKSPACE/build-dekotools/dekodef" "$DEVKITPRO/tools/bin/"
	cp "$WORKSPACE/build-dekotools/dekomme" "$DEVKITPRO/tools/bin/"
	touch "$WORKSPACE/lock-build-dekotools"
}

dkpr_build_deko3d() {
	[ -d "$WORKSPACE/deko3d" ] || git clone --depth=1 https://github.com/devkitPro/deko3d "$WORKSPACE/deko3d"
	cd "$WORKSPACE/deko3d"
	gmake -j$NPROC
	cp -rv "$WORKSPACE/deko3d/include" "$DEVKITPRO/libnx/"
	cp -rv "$WORKSPACE/deko3d/lib" "$DEVKITPRO/libnx/"
	touch "$WORKSPACE/lock-build-deko3d"
}

dkpr_build_uam() {
	[ -d "$WORKSPACE/uam" ] || git clone --depth=1 https://github.com/devkitPro/uam "$WORKSPACE/uam"
	cd "$WORKSPACE/uam"
	[ -d "$WORKSPACE/build-uam" ] || meson setup "$WORKSPACE/build-uam"
	cd "$WORKSPACE/build-uam" && meson compile
	cp -v "$WORKSPACE/build-uam/uam" "$DEVKITPRO/tools/bin/"
	touch "$WORKSPACE/lock-build-uam"
}

[ -f "$WORKSPACE/make-ramdisk" ] || dkpr_make_ramdisk
mkdir -p "$PREFIX"

[ -f "$WORKSPACE/lock-build-binutils" ] || dkpr_build_binutils
[ -f "$WORKSPACE/lock-build-gcc-stage1" ] || dkpr_build_gcc_stage1
which "$TARGET-as" "$TARGET-ld" "$TARGET-gcc"
[ -f "$WORKSPACE/lock-build-newlib" ] || dkpr_build_newlib
[ -f "$WORKSPACE/lock-build-gcc-stage2" ] || dkpr_build_gcc_stage2

[ -f "$WORKSPACE/lock-make-fakeroot" ] || dkpr_make_fakeroot
[ -f "$WORKSPACE/lock-build-libnx" ] || dkpr_build_libnx
[ -f "$WORKSPACE/lock-build-switch-tools" ] || dkpr_build_switch_tools
[ -f "$WORKSPACE/lock-build-dekotools" ] || dkpr_build_dekotools
[ -f "$WORKSPACE/lock-build-deko3d" ] || dkpr_build_deko3d
[ -f "$WORKSPACE/lock-build-uam" ] || dkpr_build_uam

cd "$PROJECTDIR"
gmake -j8
