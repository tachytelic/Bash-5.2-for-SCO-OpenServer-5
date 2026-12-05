# bash 4 and 5 on OpenServer 5: what was actually wrong

Background notes for the [bash 5.2 port](README.md). None of this is needed
to install or use the shell. It is here because the conclusion it replaces,
that bash 4 and 5 cannot work on OpenServer 5, stood for years and is still
repeated in places.

## The symptom

Every bash from 4.0 onward, built on OpenServer 5 by any route, produced a
shell that did this:

```
$ bash -c 'echo a; echo b'
a
a
<30 KB of heap contents>
```

It reproduced across 4.0, 4.4 and 5.2, which spans thirteen years of
upstream development, bash 4.0 being February 2009 and 5.2 September 2022.
It also reproduced under GCC 3.4.6 at `-O2`, under GCC 3.4.6 at `-O0`, and
under a specially bootstrapped GCC 4.2.4, byte for byte identically each
time, which ruled out the compiler. On that evidence it was recorded as
something structural about bash 4+ and this platform.

There were three separate faults, in three different places, and only one
of them was SCO's.

## 1. `fpurge`, which is bash's bug rather than SCO's

Since 4.0, bash calls `fpurge (stdout)` after every builtin, from
`execute_cmd.c`, `builtins/common.c`, `redir.c` and `subst.c`. OpenServer 5
has no `fpurge`, so bash falls back to its own `lib/sh/fpurge.c` and takes
the SystemV branch:

```c
fp->_ptr = fp->_base;
fp->_cnt = 0;
```

OpenServer 5's stdio is SVR3 derived, and its `<stdio.h>` says of `__base`,
in those words, "the buffer (not really)". Resetting the write pointer to it
does not empty the stream, it aims it somewhere wrong. The next builtin's
output then flushes the stale buffer and whatever happens to follow it on
the heap, which is exactly the `a\na\n<heap>` signature. This is also why
the fault only ever appeared for builtin output following an earlier
builtin, and never for external commands.

The fix rests on an observation about how bash uses the call: it only ever
purges output streams, and it flushes them first. So the right behaviour
here for a write stream is to flush rather than discard, and for a read
stream to zero the count so the next `getc` refills from the descriptor:

```c
if (fp->__flag & _IOWRT)
  return fflush (fp);
fp->__cnt = 0;
return 0;
```

Four lines of code, and a blocker that had stood since bash 4.0 is gone.

## 2. SCO's `imaxdiv` is broken, and bash 5 uses it for division

With the shell no longer corrupting its own output, a second fault surfaced
that had been hidden behind it: `$((7/2))` dumped core, and `$((-5/2))`
printed `5`.

OpenServer 5's libc exports `imaxdiv`, so bash's configure finds it and
compiles `/` and `%` in arithmetic expansion to use it. It **raises SIGFPE**
on some arguments, confirmed by a three line C program outside bash
entirely, and returns the wrong sign when it does not fault. Plain 64 bit
division through libgcc is correct, so the fix is to tell configure the
function is not there:

```
ac_cv_func_imaxdiv=no
```

bash 3.2 has no `imaxdiv` code path at all, which is why 3.2.57 never showed
this and why nobody had found it.

## 3. `strtoimax` is missing, and bash's own test for that is inverted

SCO declares `strtoimax` in `<inttypes.h>` and does not define it in libc,
so `ac_cv_func_strtoimax=no` is needed, which is what leaves
`HAVE_STRTOIMAX` undefined.

That alone still does not link. bash ships its own replacement at
`lib/sh/strtoimax.c`, and `m4/strtoimax.m4` decides whether to compile it.
Its comment states the intent plainly, "Make sure we replace strtoimax if we
don't have a declaration", and then the code does the opposite:

```m4
if test $bash_cv_func_strtoimax = yes; then
AC_LIBOBJ(strtoimax)
fi
```

`bash_cv_func_strtoimax` is `yes` when the platform already **has** a usable
`strtoimax`, which is precisely when the replacement is not wanted. A
platform without one takes the `no` branch, gets no replacement, and fails
at the link with `strtoimax` undefined, referenced from `general.o`.

This is an upstream bash bug, invisible on any platform that has the
function. Two hunks in the patch invert the test: one in `m4/strtoimax.m4`,
so the fix survives anyone regenerating `configure`, and one in the
generated `configure` itself, which is what actually runs, because there is
no autoconf on the SCO box to regenerate it with.

## Two more upstream bugs, incidentally

Neither is SCO specific. They are simply latent on a platform with this
combination of headers:

- `include/posixselect.h` and `lib/readline/posixselect.h` use `sigset_t`
  without including `<signal.h>`.
- `lib/readline/input.c` declares `readfds` under `#if defined
  (HAVE_PSELECT)` but uses it for `HAVE_SELECT` as well.

## The patch, hunk by hunk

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

## What `build.sh` does

1. Fetches `bash-5.2.tar.gz` from gnu.org if it is not already present.
2. Applies `patches/bash-5.2-sco.patch`.
3. Configures under bash with `LIBS=-lsocket`, without which `gethostname`
   is not found and bash's own replacement then clashes with SCO's
   prototype, plus the two `ac_cv_func_*` answers.
4. Strips `-b elf` from the generated Makefiles. Bash's configure detects
   SCO and adds it to `LOCAL_CFLAGS`. It is a GCC 2.95 binary format
   selector; GCC 3.4+ requires it at the start of the command line and
   errors out when it appears mid-line. GCC 3.4+ defaults to ELF on this
   target anyway.
5. Touches `parser-built`, `y.tab.c` and `y.tab.h`, so make does not try to
   regenerate the parser with SCO's bison 1.75. Unlike the 3.2.57 port, no
   externally generated parser is needed: the 5.2 tarball ships one.
6. Builds, installs to a staging tree with `DESTDIR` so the compiled-in
   prefix matches the install location, and strips.

It configures at the real prefix and stages with `DESTDIR` deliberately.
Configuring at the build directory instead, as the 3.2.57 port did, compiles
the build path into the binary as its locale and documentation path, so the
shipped shell looks for its message catalogues somewhere that will never
exist on a user's machine.

## Why the loadable builtin examples are excluded

`examples/loadables/` holds about 37 small builtins (`basename`, `sleep`,
`tee`, `finfo` and so on) that bash can `enable -f` at runtime. Most compile
here without complaint. Two do not:

- `id.c` redeclares `getgrgid()` K&R style and unguarded, while the
  `getpwuid()` line directly above it is guarded by `HAVE_GETPW_DECLS`.
  SCO's `<grp.h>` has a real prototype and `gid_t` is subject to default
  promotion, so GCC 3.4 refuses the pair. Adding the same guard fixes it.
- `getconf.c` uses `_SC_` and `_PC_` constants that OpenServer 5 does not
  define. This one is not worth fixing. A `getconf` reporting invented
  limits would be worse than no `getconf`.

They are upstream examples rather than part of the shell. `build.sh`
excludes the directory outright rather than leaving it to fail, because
`gmake install` recurses into it with a leading `-`, so the compile errors
print and are then ignored, which makes a clean build look broken.

## bash's own test suite

`gmake tests` runs 83 test groups, with a pty allocated so the tests that
want a controlling terminal can have one. 54 produce no output at all, which
is what bash treats as success. 29 produce diff output, 1131 lines of it,
all accounted for:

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
differences stand. That is the weakest part of this verification: the
attribution is reasoned from the diffs rather than proved by a clean run.

## The one real platform limitation it found

`run-cond` expects two lines that this build does not produce, and the cause
is not bash. **SCO's POSIX regex does not support two character classes
inside one bracket expression.** The suite matches against
`([[:alpha:][:blank:]]*)- ([[:digit:]]*) - (.*)$`, which never matches here.

Narrowed down, with the same script run on a Linux host as a control:

| Pattern against `Dog name - 01 - Wiggles` | SCO 5.0.7 | Linux |
|---|---|---|
| `([[:alpha:][:blank:]]*)- ([[:digit:]]*) - (.*)$` | no match | match |
| `([[:upper:][:lower:]]*)` | no match | match |
| `([[:alpha:]]*)` | match | match |
| `(.*)- (.*) - (.*)$` | match | match |
| `([a-zA-Z ]*)- ([0-9]*) - (.*)$` | match | match |

A single class works, and an explicit range is the workaround. Combining two
classes in one bracket silently fails to match rather than erroring, which
is the dangerous part. **bash 3.2.57 behaves identically**, so this is not a
regression and has been true of every bash ever run on this platform. It is
in libc's `regcomp`/`regexec`, not in the shell, so it affects anything on
the box that calls `regcomp`, not just `[[ =~ ]]`.
