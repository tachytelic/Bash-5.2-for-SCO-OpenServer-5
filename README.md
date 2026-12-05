# GNU bash 5.2 for SCO OpenServer 5

[GNU bash 5.2](https://www.gnu.org/software/bash/) built for **SCO
OpenServer 5.0.7**, replacing the 3.2.57 build that was the best available
here before. Associative arrays, `mapfile`, `globstar`, `coproc` and the
rest of bash 4 and 5 all work.

Installs under `/usr/local`, alongside SCO's own shells rather than over
them. No runtime prerequisites.

## Install

Two ways. The tarball is quicker. The VOLs package is tidier if you want
`custom` and Software Manager to track the software, verify it against its
own checksums and remove it cleanly.

### As a tarball

```sh
cd /usr/local
/usr/local/bin/curl -LO https://github.com/tachytelic/Bash-5.2-for-SCO-OpenServer-5/releases/download/v2.0.0/bash-5.2-sco.tar.gz
gunzip -c bash-5.2-sco.tar.gz | tar xf -
/usr/local/bash-5.2/bin/bash --version
```

That should print:

```
GNU bash, version 5.2.0(1)-release (i686-pc-sco3.2v5.0.7)
```

### As a VOLs package

`custom`-installable media, for installing through Software Manager rather
than by unpacking a tarball. As root:

```sh
/usr/local/bin/curl -LO https://github.com/tachytelic/Bash-5.2-for-SCO-OpenServer-5/releases/download/v2.0.0/bash-5.2-vols.tar.gz
gzip -dc bash-5.2-vols.tar.gz | tar xvf -
/etc/custom -i -z `pwd`/bash-5.2-vols -p Tachytelic:BASH
```

Check it, and remove it, with:

```sh
/etc/custom -p Tachytelic:BASH -v strict
/etc/custom -p Tachytelic:BASH -r
```

The real files land under `/opt/K/Tachytelic/BASH/5.2/`, and all 55 of them
are exported as symlinks to **`/usr/local/bash-5.2/`**, not to `/usr/local`
as most of these packages do. Two reasons, and they are the same reason the
tarball unpacks where it does: that path is compiled into the binary, so the
manual pages and message catalogues have to be reachable there; and
exporting `bin/bash` onto `/usr/local/bin` would overwrite an existing
bash 3.2.57 symlink, which this package has no business touching.

One wrinkle on removal: `custom -r` takes away all 55 symlinks but leaves
the empty directory skeleton under `/usr/local/bash-5.2` behind, 87
directories of it, mostly one per locale. Nothing uses them and
`find /usr/local/bash-5.2 -depth -type d -exec rmdir {} \;` clears them.

### Either way

Then reach bash by absolute path, put it on your `PATH`, or make a symlink:

```sh
ln -s /usr/local/bash-5.2/bin/bash /usr/local/bin/bash52
```

Three things worth knowing:

- **Use the full path to `curl`.** OpenServer's own curl 7.15.0 at
  `/usr/bin/curl` cannot verify a current GitHub certificate and exits 60,
  and it usually wins a bare `curl` because `/usr/local/bin` is last on the
  stock `PATH` when it is on it at all. If you have no modern curl yet,
  [curl 7.88.1](https://github.com/tachytelic/curl-7.88.1-for-SCO-OpenServer-5)
  is the one file you need to `scp` across; everything after it fetches over
  HTTPS.
- **Unpack the tarball in `/usr/local`.** The prefix is compiled in, so the
  manual pages and message catalogues are looked up under
  `/usr/local/bash-5.2`. The shell runs from anywhere, but somewhere else
  costs you those. The VOLs package puts them there for you.
- **Nothing stock is touched.** `/bin/sh`, SCO's `/usr/bin/bash` 3.1.17 and
  any existing `/usr/local/bin/bash` symlink are all left as they are.
  Repointing that symlink is your call; several build scripts in these repos
  use whatever it points at as their `CONFIG_SHELL`.

## What you get over 3.2.57

The 3.2 line dates from 2006. All of these arrived in bash 4.0 or later, and
are what scripts written this decade expect:

- `mapfile` / `readarray` (4.0)
- Associative arrays, `declare -A` (4.0)
- `&>` and `|&` redirection shortcuts (4.0)
- `${var^^}` and `${var,,}` case conversion (4.0)
- `globstar`, so `**` recurses (4.0)
- `coproc` (4.0)
- `printf -v` into a variable (4.1)
- Negative array subscripts (4.2)
- `wait -n`, `local -`, `declare -n` namerefs (4.3)
- `${var@Q}` and the other `@` transformations (4.4)

## Known limitation

Not this port's doing, but it will bite you in a script: **SCO's regex
cannot combine two character classes in one bracket expression.**
`[[:alpha:][:blank:]]` matches nothing, and does so silently rather than
erroring. A single class works and an explicit range such as `[a-zA-Z ]` is
the workaround. It is in libc, so bash 3.2.57 and anything else calling
`regcomp` behave the same way.

The loadable builtin examples in `examples/loadables/` are not built; see
[NOTES.md](NOTES.md). bash itself is complete.

## Verified

48 of 48 checks, run against the release tarball installed at the path
above, on two OpenServer 5.0.7 machines: the ESXi build server, and a
Proxmox guest that already had bash 3.2.57 installed, which the install left
alone. The checks cover the three faults this port fixes, every bash 4 and 5
feature listed above, and core shell behaviour against regressions.

Run it against your own build:

```sh
sh tools/test-bash52.sh /usr/local/bash-5.2/bin/bash
```

bash's own `gmake tests` was also run and every divergence accounted for,
almost all of it the absence of any UTF-8 locale on OpenServer.
[NOTES.md](NOTES.md) has the breakdown.

## Building from source

You should not need to: the release tarball is what `build.sh` produces. To
rebuild, run it **on the SCO box**, in a writable directory on `/u1`:

```sh
./build.sh
```

It needs **GCC 3.4.6**, which is what this is verified with and which
`build.sh` requires; the stock 2.95.3 is C89 only and is refused. Also
`/usr/gnu/bin/gmake` and `/usr/bin/patch`, both of which ship with
OpenServer, and any bash as the configure shell, because OpenServer's
`/bin/sh` is the original Bourne shell and takes over ten minutes on bash's
configure against well under a minute otherwise.

The patch is `patches/bash-5.2-sco.patch`, six hunks across six files, five
of which fix upstream bash bugs rather than anything about SCO.
[NOTES.md](NOTES.md) explains each one.

## Why this was thought impossible

For years, bash 4 and later on OpenServer 5 produced a shell that printed
`a`, then `a` again, then 30 KB of heap contents, for `bash -c 'echo a; echo
b'`. It reproduced across three bash versions and three compilers, so it was
recorded as structural and the platform was left on 3.2.57.

It was three unrelated bugs, and only one of them was SCO's: bash's own
`fpurge` fallback corrupting SVR3 stdio, SCO's `imaxdiv` raising SIGFPE,
and an inverted test in bash's `m4/strtoimax.m4`. The full account is in
**[NOTES.md](NOTES.md)**.

## Relationship to the 3.2.57 port

This supersedes it for anything new.
[v1.0.0](https://github.com/tachytelic/Bash-5.2-for-SCO-OpenServer-5/releases/tag/v1.0.0)
of this repository is still there and is still the easier build on a box
with only GCC 2.95.3. Its patch bundle and pre-generated parser remain in
`patches/`.

## Repository layout

```
build.sh                             Native build script. Run on the SCO box.
NOTES.md                             Why bash 4+ was thought impossible here
patches/
  bash-5.2-sco.patch                 The six hunks
  bash-3.2-upstream-001-to-057.patch Kept from the 3.2.57 port
  y.tab.c, y.tab.h                   Kept from the 3.2.57 port; 5.2 ships
                                     its own parser, so unused here
tools/
  test-bash52.sh                     The verification script
```

Both the prebuilt tarball and the VOLs media ship via the
**[Releases](../../releases)** page rather than in the clone:
`bash-5.2-sco.tar.gz` and `bash-5.2-vols.tar.gz`, 2.9 MB and 3.1 MB.

## License

GNU bash is copyright the Free Software Foundation and distributed under
[GPLv3+](https://www.gnu.org/licenses/gpl-3.0.html). The prebuilt binary is
bash 5.2 with `patches/bash-5.2-sco.patch` applied, and inherits bash's
GPLv3+. The build script and test script are MIT, see [LICENSE](LICENSE).

## See also

- [curl-7.88.1 for SCO](https://github.com/tachytelic/curl-7.88.1-for-SCO-OpenServer-5)
  the natural first install on a fresh SCO box.
- [GNU tar 1.34 for SCO](https://github.com/tachytelic/Tar-1.34-for-SCO-OpenServer-5)
  for `gtar xzf` in one step.
- [More SCO OpenServer 5 binaries](https://scoexpert.com/guides/sco-openserver-5-binaries/)
  the hub.
