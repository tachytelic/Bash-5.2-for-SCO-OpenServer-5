# GNU bash 5.2 for SCO OpenServer 5

A working build of [GNU bash 5.2](https://www.gnu.org/software/bash/) for
**SCO OpenServer 5.0.7**.

```
$ bash --version
GNU bash, version 5.2.0(1)-release (i686-pc-sco3.2v5.0.7)

$ bash -c 'echo a; echo b'
a
b

$ bash -c 'echo $((7/2)) $((-5/2))'
3 -2
```

The last two commands are the point of this port. Both of them used to
fail, and for years that was taken to mean bash 4 and 5 could not work on
this platform at all. There turned out to be three separate faults, and
only one of them was anything to do with SCO.

## Install

> **Fresh SCO box?** Install [curl with TLS](https://github.com/tachytelic/curl-7.88.1-for-SCO-OpenServer-5)
> first. That is the only file that needs to be transferred with `scp`.
> After that, every release on tachytelic/\* fetches over HTTPS from GitHub.

```sh
# On the SCO box
cd /usr/local
/usr/local/bin/curl -LO https://github.com/tachytelic/Bash-5.2-for-SCO-OpenServer-5/releases/download/v2.0.0/bash-5.2-sco.tar.gz
gunzip -c bash-5.2-sco.tar.gz | tar xf -
/usr/local/bash-5.2/bin/bash --version
```

Note the absolute path to `curl`. OpenServer ships its own curl 7.15.0 at
`/usr/bin/curl`, built against OpenSSL 0.9.7g, and `/usr/local/bin` is last
on the stock `PATH` when it is there at all. A bare `curl` therefore tends
to resolve to the 2005 one, which cannot verify a current GitHub
certificate and exits 60 with a certificate error. That is correct
behaviour from a 2005 binary rather than a fault, and using the full path
is the fix.

The tarball carries the `bash-5.2/` directory itself, so unpacking it in
`/usr/local` puts it at `/usr/local/bash-5.2`, which is the prefix compiled
into the binary. The shell runs correctly from anywhere, but its message
catalogues and manual pages are looked up under that path, so unpacking it
somewhere else costs you those.

Reach it by absolute path, or put it on your `PATH`, or make your own
symlink:

```sh
ln -s /usr/local/bash-5.2/bin/bash /usr/local/bin/bash52
```

Nothing here replaces a stock SCO tool. In particular SCO's own
`/usr/bin/bash` 3.1.17 is left alone, and so is `/bin/sh`, which is
OpenServer's original Bourne shell. If you previously installed
[bash 3.2.57](https://github.com/tachytelic/Bash-5.2-for-SCO-OpenServer-5/releases/tag/v1.0.0)
and symlinked it to `/usr/local/bin/bash`, this release does not touch that
symlink either. Repointing it is your decision, not the package's, and
worth a thought first: several build scripts in these repos use whatever
`/usr/local/bin/bash` is as their `CONFIG_SHELL`.

## What you get that 3.2.57 did not have

The 3.2 line dates from 2006. These are the things scripts written this
decade actually reach for, and all of them arrived in bash 4.0 or later:

- `mapfile` / `readarray` (4.0)
- Associative arrays, `declare -A` (4.0)
- `&>` and `|&` redirection shortcuts (4.0)
- `${var^^}` and `${var,,}` case conversion (4.0)
- `globstar`, so `**` recurses (4.0)
- `coproc` (4.0)
- `printf -v` into a variable (4.1)
- Negative array subscripts (4.2)
- `${var@Q}` and the other `@` transformations (4.4)
- `wait -n`, `local -`, `nameref` variables with `declare -n` (4.3)

## Why this was thought impossible, and what was actually wrong

Every bash from 4.0 onward, built on OpenServer 5 by any route, produced a
shell with this symptom:

```
$ bash -c 'echo a; echo b'
a
a
<30 KB of heap contents>
```

It was reproducible across 4.0, 4.4 and 5.2, which spans thirteen years
of upstream development, bash 4.0 being February 2009 and 5.2 September
2022, so it was recorded as something structural about bash 4+ and this
platform. It was also reproduced under GCC 3.4.6 at
`-O2`, under GCC 3.4.6 at `-O0`, and under a specially bootstrapped GCC
4.2.4, byte for byte identically each time, which ruled out the compiler.

There were three separate faults, in three different places.

### 1. `fpurge`, and it is bash's bug, not SCO's

Since 4.0, bash calls `fpurge (stdout)` after every builtin, from
`execute_cmd.c`, `builtins/common.c`, `redir.c` and `subst.c`. OpenServer
5 has no `fpurge`, so bash falls back to its own `lib/sh/fpurge.c`, and
takes the SystemV branch:

```c
fp->_ptr = fp->_base;
fp->_cnt = 0;
```

OpenServer 5's stdio is SVR3 derived, and its `<stdio.h>` says of
`__base`, in those words, "the buffer (not really)". Resetting the write
pointer to it does not empty the stream, it aims it somewhere wrong. The
next builtin's output then flushes the stale buffer and whatever happens
to follow it on the heap, which is exactly the `a\na\n<heap>` signature.

This is why the fault only ever appeared for builtin output that followed
an earlier builtin, and never for external commands.

The fix rests on an observation about how bash uses the call: it only ever
purges output streams, and it flushes them first. So on OpenServer 5 the
right behaviour for a write stream is to flush it rather than discard it,
and for a read stream to zero the count so the next `getc` refills from
the descriptor:

```c
if (fp->__flag & _IOWRT)
  return fflush (fp);
fp->__cnt = 0;
return 0;
```

Four lines of code, and a blocker that had stood since bash 4.0 is gone.

### 2. SCO's `imaxdiv` is broken, and bash 5 uses it for division

With the shell no longer corrupting its own output, a second fault
surfaced that had been hidden behind it: `$((7/2))` dumped core, and
`$((-5/2))` printed `5`.

OpenServer 5's libc exports `imaxdiv`, so bash's configure finds it and
compiles `/` and `%` in arithmetic expansion to use it. It **raises
SIGFPE** on some arguments, confirmed by a three line C program outside
bash entirely, and returns the wrong sign when it does not fault. Plain
64 bit division through libgcc is correct, so the fix is to tell configure
the function is not there:

```
ac_cv_func_imaxdiv=no
```

bash 3.2 has no `imaxdiv` code path at all, which is why 3.2.57 never
showed this and why nobody had found it.

### 3. `strtoimax` is missing, and bash's own test for that is inverted

SCO declares `strtoimax` in `<inttypes.h>` and does not define it in libc.
So `ac_cv_func_strtoimax=no` is needed, which is what leaves
`HAVE_STRTOIMAX` undefined.

That alone still does not link. bash ships its own replacement at
`lib/sh/strtoimax.c`, and `m4/strtoimax.m4` decides whether to compile it.
Its comment states the intent plainly, "Make sure we replace strtoimax if
we don't have a declaration", and then the code does the opposite:

```m4
if test $bash_cv_func_strtoimax = yes; then
AC_LIBOBJ(strtoimax)
fi
```

`bash_cv_func_strtoimax` is `yes` when the platform already **has** a
usable `strtoimax`, which is precisely when the replacement is not wanted.
A platform without one takes the `no` branch, gets no replacement, and
fails at the link with `strtoimax` undefined, referenced from `general.o`.

This is an upstream bash bug rather than anything to do with SCO. It is
simply invisible on any platform that has the function. Two of the hunks in
the patch invert the test: one in `m4/strtoimax.m4`, so the fix survives
anyone regenerating `configure`, and one in the generated `configure`
itself, which is what actually runs, because there is no autoconf on the
SCO box to regenerate it with.

### Two more upstream bugs, incidentally

Neither is SCO specific, they are just latent on a platform with this
combination of headers:

- `include/posixselect.h` and `lib/readline/posixselect.h` use `sigset_t`
  without including `<signal.h>`.
- `lib/readline/input.c` declares `readfds` under `#if defined
  (HAVE_PSELECT)` but uses it for `HAVE_SELECT` as well.

## The patch

`patches/bash-5.2-sco.patch`, six hunks across six files, plus the two
`ac_cv_func_*` answers above, which `build.sh` passes to configure.

```
configure                    |  2 +-
m4/strtoimax.m4              |  8 +++++++-
lib/sh/fpurge.c              | 11 +++++++++++
include/posixselect.h        |  1 +
lib/readline/posixselect.h   |  1 +
lib/readline/input.c         |  2 +-
```

Only `lib/sh/fpurge.c` is SCO specific. The `configure` and
`m4/strtoimax.m4` hunks fix an upstream bug, and the remaining three fix
upstream bugs that happen to be latent anywhere else.

## Building from source

You do not need to: the release tarball is what `build.sh` produces. To
rebuild, run it **on the SCO box**, in a writable directory on `/u1`:

```sh
cd /u1/bash52-port
./build.sh
```

### Requirements

- **GCC 3.4.6**, which is what this is verified with. There is no packaged
  release of it yet; it bootstraps from the stock 2.95.3.
  `build.sh` refuses the stock 2.95.3: it is C89 only and has never been
  tried on bash 5.2, and given that the bug this port exists to fix was a
  silent memory corruption, shipping a binary from an untested compiler is
  not a reasonable trade.
- `/usr/gnu/bin/gmake` (GNU make 3.80, ships with OpenServer) and
  `/usr/bin/patch`.
- **A working bash as the configure shell.** SCO's own `/usr/bin/bash`
  3.1.17 is enough, and so is 3.2.57. This is not a bootstrap
  requirement: it is that OpenServer's `/bin/sh` is the original Bourne
  shell and takes over ten minutes on bash's configure, against well under
  a minute under any bash.

### What `build.sh` does

1. Fetches `bash-5.2.tar.gz` from gnu.org if it is not already present.
2. Applies `patches/bash-5.2-sco.patch`.
3. Configures under bash with `LIBS=-lsocket`, without which
   `gethostname` is not found and bash's own replacement then clashes
   with SCO's prototype, plus the two `ac_cv_func_*` answers.
4. Strips `-b elf` from the generated Makefiles. Bash's configure detects
   SCO and adds it to `LOCAL_CFLAGS`. It is a GCC 2.95 binary format
   selector; GCC 3.4+ requires it at the start of the command line and
   errors out when it appears mid-line. GCC 3.4+ defaults to ELF on this
   target anyway.
5. Touches `parser-built`, `y.tab.c` and `y.tab.h`, so make does not try
   to regenerate the parser with SCO's bison 1.75. Unlike the 3.2.57 port,
   no externally generated parser is needed: the 5.2 tarball ships one.
6. Builds, installs to `./install/`, strips.

## What was verified

On two OpenServer 5.0.7 machines, in both cases against the binary from the
release tarball unpacked at the documented path rather than a build tree.
Both are two-processor MPX kernels. One is the build server, an ESXi guest
on emulated LSI SCSI hardware (node `scosysv`); the other is a Proxmox
guest on virtio storage and networking (node `scoscsi`), which also had
bash 3.2.57 already installed, this being the common case. The install
left that and its symlink alone.

`tools/test-bash52.sh` runs 48 checks and all 48 pass on both. It is in the
repository so you can run it against your own build:

```sh
sh tools/test-bash52.sh /usr/local/bash-5.2/bin/bash
```

The three fixed faults, directly:

| Check | Result |
|---|---|
| `echo a; echo b`, and the three and four builtin variants | correct |
| `$((7/2))`, `$((-5/2))`, `$((-5%2))`, `$((2/7))`, `$((-8/2))` | `3`, `-2`, `-1`, `0`, `-4` |
| `$((9223372036854775807))`, `$((16#ff))`, `let` with a 19 digit value | correct |

The bash 4 and 5 features that were the reason for the upgrade:
associative arrays including `unset` of one key, `mapfile`, `readarray`,
`${var^^}` and `${var,,}`, `printf -v`, negative subscripts, `&>`,
`globstar`, `coproc`, `declare -n` namerefs, `${var@Q}`, `local -`,
`wait -n`. All correct.

Core shell behaviour, checked for regressions against what 3.2.57 already
did: indexed arrays, `${var/pat/repl}`, `[[ =~ ]]`, `extglob`, process
substitution, here strings, nested command substitution, indirect
expansion, `pipefail`, `set -u`, `trap EXIT`, C style `for ((;;))`,
`while read`, external commands and their exit status, and the closed
stdout path. All correct.

### bash's own test suite

`gmake tests` runs 83 test groups, with a pty allocated so the tests that
want a controlling terminal can have one. 54 produce no output at all,
which is what bash treats as success. 29 produce diff output, 1131 lines
of it, and all of it is accounted for:

| Test group | Lines | Cause |
|---|---|---|
| `run-intl` | 1061 | OpenServer has no UTF-8 or multibyte locale. Its locales are the old 8 bit ones. |
| `run-glob-test` | 41 | Multibyte collation, plus globs against an unreadable directory, which root can read anyway |
| `run-execscript` | 15 | Run as root, no job control under a pty this way, and this box's own `/etc/profile` banner printing into the test output |
| `run-test`, `run-new-exp` | 3 each | Run as root. In `run-new-exp` the entire difference is the prompt: `host(2)[5.2]#` where `$` was expected |
| `run-cond` | 2 | A real platform limitation, see below |
| `run-heredoc` | 2 | SCO's `grep` words its error differently: `cannot open file *.c for reading` against `*.c: No such file or directory` |
| `run-alias`, `run-builtins`, `run-printf`, `run-vredir` | 1 each | Locale again, and one error message wording |

bash warns about most of that itself, in the output: "the test suite should
not be run as root", and "the text of a system error message may vary
between systems and produce diff output". The box has no ordinary user
account, and one was not created to get a cleaner run, so the root related
differences stand.

### The one real platform limitation it found

`run-cond` expects two lines that this build does not produce, and the
cause is not bash. **SCO's POSIX regex does not support two character
classes inside one bracket expression.** The suite matches against
`([[:alpha:][:blank:]]*)- ([[:digit:]]*) - (.*)$`, which never matches
here.

Narrowed down, with the same script run on a Linux host as a control:

| Pattern against `Dog name - 01 - Wiggles` | SCO 5.0.7 | Linux |
|---|---|---|
| `([[:alpha:][:blank:]]*)- ([[:digit:]]*) - (.*)$` | no match | match |
| `([[:upper:][:lower:]]*)` | no match | match |
| `([[:alpha:]]*)` | match | match |
| `(.*)- (.*) - (.*)$` | match | match |
| `([a-zA-Z ]*)- ([0-9]*) - (.*)$` | match | match |

So a single class works, and an explicit range is the workaround. Combining
two classes in one bracket silently fails to match rather than erroring.
**bash 3.2.57 behaves identically**, so this is not a regression and has
been true of every bash ever run on this platform. It is in libc's
`regcomp`/`regexec`, not in the shell.

## What is not included

**The loadable builtin examples are not built.** `examples/loadables/`
holds about 37 small builtins (`basename`, `sleep`, `tee`, `finfo` and so
on) that bash can `enable -f` at runtime. Most of them compile here
without complaint, but two do not:

- `id.c` redeclares `getgrgid()` K&R style and unguarded, while the
  `getpwuid()` line directly above it is guarded by `HAVE_GETPW_DECLS`.
  SCO's `<grp.h>` has a real prototype and `gid_t` is subject to default
  promotion, so GCC 3.4 refuses the pair. Adding the same guard fixes it.
- `getconf.c` uses `_SC_` and `_PC_` constants that OpenServer 5 does not
  define. This one is not worth fixing. A `getconf` that reports invented
  limits would be worse than no `getconf`.

They are upstream examples rather than part of the shell, and bash is
complete without them. The reason `build.sh` excludes the directory
outright instead of leaving it is that `gmake install` recurses into it
with a leading `-`, so the compile errors get printed and then ignored,
which makes a clean build look broken.

## Relationship to the 3.2.57 port

This supersedes
[bash 3.2.57](https://github.com/tachytelic/Bash-5.2-for-SCO-OpenServer-5/releases/tag/v1.0.0)
for anything new. 3.2.57 is still a perfectly good shell and is still
useful in one specific way: it needs no GCC 3.4.6, so it is the easier
build on a box that has only the stock 2.95.3. Its build script and
patch bundle remain in this repository's history, and `patches/` still
carries the 57 upstream 3.2 patches and the pre-generated parser it
needed.

## Repository layout

```
build.sh                             Native build script. Run on the SCO box.
patches/
  bash-5.2-sco.patch                 The six hunks described above
  bash-3.2-upstream-001-to-057.patch Kept from the 3.2.57 port
  y.tab.c, y.tab.h                   Kept from the 3.2.57 port, which needed
                                     an externally generated parser. 5.2
                                     ships its own, so these are unused here.
tools/
  test-bash52.sh                     The verification script. Run on the box.
LICENSE                              MIT, covering the build script and patch
README.md                            This file
```

The prebuilt tarball ships via the **[Releases](../../releases)** page.

## License

GNU bash is copyright the Free Software Foundation and distributed under
[GPLv3+](https://www.gnu.org/licenses/gpl-3.0.html). The prebuilt binary
is bash 5.2 with the six hunks in `patches/bash-5.2-sco.patch` applied,
and inherits bash's GPLv3+.

The build script and the test script are released under the MIT license,
see [LICENSE](LICENSE).

## See also

- [curl-7.88.1 for SCO](https://github.com/tachytelic/curl-7.88.1-for-SCO-OpenServer-5)
  the natural first install on a fresh SCO box.
- [GNU tar 1.34 for SCO](https://github.com/tachytelic/Tar-1.34-for-SCO-OpenServer-5)
  for `gtar xzf` in one step.
- [More SCO OpenServer 5 binaries](https://scoexpert.com/guides/sco-openserver-5-binaries/)
  the hub.
