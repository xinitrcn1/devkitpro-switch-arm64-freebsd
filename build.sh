#!/bin/sh -ex
PATCHDIR="$PWD/patches"
PREFIX="$PWD/prefix"
TARGET=aarch64-none-elf
WORKSPACE="$PWD/workspace"
NPROC=8
export PATH="$PREFIX/bin:$PATH"

dkpr_make_ramdisk() {
	mkdir -p workspace
	mount -t tmpfs -o size=8G workspace workspace
	touch "$WORKSPACE/ram.lock"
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
}

dkpr_build_gcc_stage2() {
	cd "$WORKSPACE/build-gcc"
	gmake all-target-libgcc -j$NPROC
	gmake all-target-libstdc++-v3
	gmake install-target-libgcc
	gmake install-target-libstdc++-v3
}

mkdir -p "$PREFIX"
[ -f "$WORKSPACE/ram.lock" ] || dkpr_make_ramdisk
dkpr_build_binutils
dkpr_build_gcc_stage1
which "$TARGET-as" "$TARGET-ld" "$TARGET-gcc"
dkpr_build_newlib
dkpr_build_gcc_stage2
