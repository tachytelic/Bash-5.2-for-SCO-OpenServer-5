#!/bin/sh
# Verify a bash 5.2 build on SCO OpenServer 5.0.7.
# usage: sh test-bash52.sh /path/to/bash
# Prints one PASS/FAIL line per check and a count at the end.
B="$1"
[ -x "$B" ] || { echo "not executable: $B"; exit 1; }
pass=0; fail=0

chk () {   # chk <name> <expected> <script>
    got=`"$B" -c "$3" 2>&1`
    if [ "$got" = "$2" ]; then
        echo "PASS  $1"
        pass=`expr $pass + 1`
    else
        echo "FAIL  $1"
        echo "        expected: [$2]"
        echo "        got:      [$got]"
        fail=`expr $fail + 1`
    fi
}

echo "=== version ==="
"$B" --version | head -1
echo
echo "=== the three bugs this port fixes ==="
chk "fpurge: two builtins in a row"        "a
b"        'echo a; echo b'
chk "fpurge: three builtins"               "1
2
3"        'echo 1; echo 2; echo 3'
chk "fpurge: builtin after builtin+pipe"   "x
y"        'echo x | cat; echo y'
chk "imaxdiv: positive division"           "3"       'echo $((7/2))'
chk "imaxdiv: negative division"           "-2"      'echo $((-5/2))'
chk "imaxdiv: negative modulo"             "-1"      'echo $((-5%2))'
chk "imaxdiv: division by larger"          "0"       'echo $((2/7))'
chk "imaxdiv: exact division"              "-4"      'echo $((-8/2))'
chk "strtoimax: INTMAX_MAX literal"        "9223372036854775807" 'echo $((9223372036854775807))'
chk "strtoimax: base conversion"           "255"     'echo $((16#ff))'
chk "strtoimax: let with big value"        "4611686018427387903" 'let x=9223372036854775807/2; echo $x'

echo
echo "=== bash 4 and 5 features, the point of the upgrade ==="
chk "associative array"        "val"      'declare -A m; m[k]=val; echo ${m[k]}'
chk "associative array keys"   "2"        'declare -A m; m[a]=1; m[b]=2; n=0; for k in "${!m[@]}"; do n=`expr $n + 1`; done; echo $n'
chk "associative array lookup" "12"       'declare -A m; m[a]=1; m[b]=2; echo ${m[a]}${m[b]}'
chk "associative array unset"  "1"        'declare -A m; m[a]=1; m[b]=2; unset m[a]; echo ${#m[@]}'
chk "mapfile"                  "p|q"      'printf "p\nq\n" | { mapfile -t v; IFS="|"; echo "${v[*]}"; }'
chk "readarray alias"          "2"        'printf "1\n2\n" | { readarray -t v; echo ${#v[@]}; }'
chk "case conversion upper"    "ABC"      'v=abc; echo ${v^^}'
chk "case conversion lower"    "abc"      'v=ABC; echo ${v,,}'
chk "printf -v"                "007"      'printf -v s "%03d" 7; echo $s'
chk "negative subscript"       "c"        'a=(a b c); echo ${a[-1]}'
chk "ampersand redirect"       "oops"     'f() { echo oops >&2; }; f &> /tmp/bt$$; cat /tmp/bt$$; rm -f /tmp/bt$$'
chk "globstar"                 "ok"       'shopt -s globstar; echo ok'
chk "coproc"                   "hi"       'coproc C { read l; echo "$l"; }; echo hi >&${C[1]}; read -u ${C[0]} r; echo "$r"'
chk "nameref declare -n"       "7"        'v=7; declare -n r=v; echo $r'
chk "quote transform @Q"       "'a b'"    "v='a b'; echo \${v@Q}"
chk "local -"                  "ok"       'f() { local -; set -e; echo ok; }; f'
chk "wait -n"                  "done"     '( exit 0 ) & wait -n; echo done'

echo
echo "=== core shell, must not have regressed ==="
chk "indexed array"            "b"        'a=(a b c); echo ${a[1]}'
chk "array length"             "3"        'a=(a b c); echo ${#a[@]}'
chk "substitution"             "xbc"      'v=abc; echo ${v/a/x}'
chk "regex match"              "yes"      '[[ foo123 =~ ^[a-z]+[0-9]+$ ]] && echo yes'
chk "extglob"                  "yes"      'shopt -s extglob; eval "case abc in @(abc|def)) echo yes;; esac"'
chk "process substitution"     "2"        'wc -l < <(printf "a\nb\n") | tr -d " "'
chk "here string"              "zz"       'cat <<< zz'
chk "command substitution"     "hello"    'echo `echo hello`'
chk "nested command subst"     "hi"       'echo $(echo $(echo hi))'
chk "function and return"      "5"        'f() { return 5; }; f; echo $?'
chk "indirect expansion"       "v"        'x=y; y=v; echo ${!x}'
chk "ANSI-C quoting"           "a	b"     'printf "%s\t%s\n" a b'
chk "pipefail"                 "1"        'set -o pipefail; false | true; echo $?'
chk "set -u"                   "ok"       'set -u; v=1; echo ok'
chk "trap and exit status"     "caught"   'trap "echo caught" EXIT; true'
chk "loop with arithmetic"     "0123"     'for ((i=0;i<4;i++)); do printf %s $i; done; echo'
chk "while read"               "a-b-"     'printf "a\nb\n" | while read l; do printf "%s-" "$l"; done; echo'
chk "external command"         "hi"       '/bin/echo hi'
chk "exit status of external"  "0"        '/bin/true; echo $?'
chk "closed stdout path"       ""         'exec >/dev/null; echo swallowed'

echo
echo "=================================="
echo "PASS: $pass   FAIL: $fail"
[ "$fail" = 0 ] || exit 1
