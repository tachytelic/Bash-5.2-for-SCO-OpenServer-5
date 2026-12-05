#!/bin/sh
# Build GNU bash 5.2 natively on SCO OpenServer 5.0.7.
#
# Run this script ON the SCO machine, in a writable directory on /u1.
#
# bash 4.x and 5.x were long believed impossible on this platform: every
# build produced a shell that printed heap garbage after the second builtin.
# That was never a compiler fault. It is a bug in bash's own
# lib/sh/fpurge.c fallback, diagnosed on 5 Sep 2026, and the fix is one of
# the four hunks in patches/bash-5.2-sco.patch. See README.md.
#
# Required on the box:
#   /usr/local/bin/gcc-3.4.6   the packaged GCC 3.4.6 (gcc-sco)
#   /usr/gnu/bin/gmake         GNU make 3.80, ships with SCO
#   a working bash             used as CONFIG_SHELL; SCO's own /usr/bin/bash
#                              3.1.17 will do, and so will our 3.2.57
#   /usr/bin/patch, and curl or wget to fetch the tarball
#
# Output: ./install/bin/bash

set -e

SCRIPT_DIR=`cd \`dirname "$0"\` && pwd`
VER=5.2
TARBALL=bash-$VER.tar.gz
SRCDIR=bash-$VER
URL=https://ftp.gnu.org/gnu/bash/$TARBALL
# The prefix is compiled into the binary (LOCALEDIR, the docs path, the
# loadables path), so it has to be the place the package really installs to,
# not the build directory. The tree is then staged under ./stage with
# DESTDIR and the tarball is made from stage/usr/local, so it unpacks in
# /usr/local and lands exactly on this prefix.
PREFIX=/usr/local/bash-$VER

PATH=/usr/local/bin:/usr/gnu/bin:/usr/ccs/bin:/usr/bin:/bin
export PATH

# --- compiler ---------------------------------------------------------
# GCC 3.4.6 is what this is verified with. The stock 2.95.3 is C89 only
# and has never been tried on bash 5.2, so refuse it rather than ship a
# binary built by an untested compiler: the failure mode this port exists
# to fix was itself a silent memory-corruption bug.
if [ -n "$GCC" ]; then
    CC="$GCC"
fi
CC="${CC:-/usr/local/bin/gcc-3.4.6}"
export CC

CCVER=`$CC -dumpversion 2>/dev/null || echo unknown`
case "$CCVER" in
    3.4.*|4.*)
        echo "Compiler: $CC ($CCVER)" ;;
    2.95.*)
        echo "ERROR: $CC is GCC $CCVER." >&2
        echo "bash 5.2 is verified only with GCC 3.4.6 here. Install gcc-sco" >&2
        echo "and re-run, or set GCC=/path/to/gcc-3.4.6." >&2
        exit 1 ;;
    *)
        echo "WARNING: $CC reports version '$CCVER', which is untested here." >&2
        echo "Verified compiler is GCC 3.4.6. Continuing anyway." >&2 ;;
esac

# --- configure shell --------------------------------------------------
# SCO's /bin/sh is the original Bourne shell and takes over ten minutes on
# bash's configure, against well under a minute under a real bash.
SHELL_BIN=`which bash 2>/dev/null || true`
if [ -z "$SHELL_BIN" ]; then
    echo "ERROR: a working bash is needed as the configure shell." >&2
    echo "SCO ships one at /usr/bin/bash." >&2
    exit 1
fi
echo "Configure shell: $SHELL_BIN"

# --- source -----------------------------------------------------------
if [ ! -f "$TARBALL" ]; then
    echo "Fetching $TARBALL..."
    if which wget >/dev/null 2>&1; then
        wget --no-check-certificate "$URL"
    elif which curl >/dev/null 2>&1; then
        curl -kLO "$URL"
    else
        echo "ERROR: no wget or curl. Drop $TARBALL next to this script." >&2
        exit 1
    fi
fi

rm -rf "$SRCDIR"
echo "Unpacking $TARBALL..."
gzip -dc "$TARBALL" | tar xf -
cd "$SRCDIR"

echo "Applying patches/bash-$VER-sco.patch (6 hunks)..."
/usr/bin/patch -p1 < "$SCRIPT_DIR/patches/bash-$VER-sco.patch"

# --- configure --------------------------------------------------------
# LIBS=-lsocket: without it gethostname is not found, and bash substitutes
#   its own replacement, which then clashes with SCO's prototype.
#
# ac_cv_func_strtoimax=no: SCO declares strtoimax in <inttypes.h> but libc
#   does not define it. This answer is what undefines HAVE_STRTOIMAX, so
#   bash does not try to call a function that is not there.
#
#   It is not sufficient on its own. bash 5.2's m4/strtoimax.m4 then has to
#   link its own replacement, and the test that decides is inverted: it
#   adds lib/sh/strtoimax.o when the platform HAS a usable strtoimax, which
#   is the one case it is not needed. A platform without one gets no
#   replacement either and the link fails on general.o. That is an upstream
#   bash bug, fixed in two of the hunks in the patch.
#
# ac_cv_func_imaxdiv=no: SCO's imaxdiv is present but BROKEN. It raises
#   SIGFPE on some arguments and returns the wrong sign on others. bash 5.x
#   uses it for / and % when configure finds it, which made $((7/2)) dump
#   core and $((-5/2)) print 5. Plain 64-bit division through libgcc is
#   correct. bash 3.2 has no imaxdiv code path, which is why 3.2.57 never
#   showed this.
echo "Configuring..."
FORCE_UNSAFE_CONFIGURE=1 \
CONFIG_SHELL="$SHELL_BIN" \
ac_cv_func_strtoimax=no \
ac_cv_func_imaxdiv=no \
"$SHELL_BIN" ./configure \
    --prefix="$PREFIX" \
    --without-bash-malloc \
    CC="$CC" \
    CFLAGS="-O2" \
    LIBS="-lsocket"

# configure adds `-b elf` to LOCAL_CFLAGS for SCO targets. That is a GCC
# 2.95 binary-format selector; GCC 3.4+ requires it at the start of the
# command line and errors out mid-line. Modern GCC defaults to ELF on this
# target anyway, so strip it.
echo "Removing -b elf from the generated Makefiles..."
for f in Makefile builtins/Makefile examples/loadables/Makefile \
         lib/glob/Makefile lib/intl/Makefile lib/malloc/Makefile \
         lib/readline/Makefile lib/sh/Makefile lib/tilde/Makefile \
         support/Makefile; do
    if [ -f "$f" ] && grep "b elf" "$f" >/dev/null 2>&1; then
        sed "s/-b elf //g" "$f" > "$f.new" && mv "$f.new" "$f"
    fi
done

# The loadable builtin EXAMPLES are deliberately not built. Two of the ~37
# in examples/loadables do not compile here:
#
#   id.c      redeclares getgrgid() K&R style, unguarded, while the
#             getpwuid() line immediately above it is guarded by
#             HAVE_GETPW_DECLS. SCO's <grp.h> has a real prototype, and
#             gid_t is subject to default promotion, so GCC 3.4 rejects the
#             pair. Adding the same guard fixes it.
#   getconf.c uses _SC_ and _PC_ constants OpenServer 5 does not define.
#             This one is not worth fixing: a getconf that reports invented
#             limits is worse than no getconf.
#
# They are upstream examples, not part of the shell, and bash is complete
# without them. The reason to exclude them rather than leave it is that
# `gmake install` recurses into that directory with a leading `-`, so the
# compile errors are printed and then ignored, which makes a clean build
# look broken. Point the recursion at a stub that does nothing.
mkdir -p no-loadables
cat > no-loadables/Makefile <<'STUB'
all install install-strip uninstall clean distclean mostlyclean maintainer-clean:
	@:
STUB
sed "s,^LOADABLES_DIR = .*,LOADABLES_DIR = `pwd`/no-loadables," Makefile > Makefile.new
mv Makefile.new Makefile

# SCO's bison is 1.75, too old for bash's parse.y. The tarball ships a
# pre-generated y.tab.c; touch it so make does not try to rebuild it.
touch parser-built y.tab.c y.tab.h

echo "Compiling..."
gmake

echo "Staging into $SCRIPT_DIR/stage$PREFIX ..."
rm -rf "$SCRIPT_DIR/stage"
gmake install DESTDIR="$SCRIPT_DIR/stage"

echo "Stripping..."
strip "$SCRIPT_DIR/stage$PREFIX/bin/bash" 2>/dev/null || true

echo "Building the release tarball..."
rm -f "$SCRIPT_DIR/bash-$VER-sco.tar.gz"
cd "$SCRIPT_DIR/stage/usr/local"
gtar czf "$SCRIPT_DIR/bash-$VER-sco.tar.gz" "bash-$VER"
cd "$SCRIPT_DIR"

B="$SCRIPT_DIR/stage$PREFIX/bin/bash"
ls -l "$B"
"$B" --version | head -1
ls -l "$SCRIPT_DIR/bash-$VER-sco.tar.gz"
echo
echo "The two checks that matter on this platform:"
echo "  $B -c 'echo a; echo b'                  # fpurge: must print a then b"
echo "  $B -c 'echo \$((7/2)) \$((-5/2))'          # imaxdiv: must print 3 -2"
echo
echo "Full suite:  sh tools/test-bash52.sh $B"
echo "Install:     cd /usr/local && gunzip -c bash-$VER-sco.tar.gz | tar xf -"
