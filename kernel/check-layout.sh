#!/bin/sh
# Reject application headers in the live EL1 C units, and check the
# actual link map, including the side of the boundary each object landed on.
set -eu
image=${1:-build/net/stack}
case "$image" in
    build/display/live|build/native/initial/kernel)
        . ./env.sh
        exec kernel/initial/check-link.sh "$image" build/native/initial ;;
esac
for file in "$image"/*.d; do
    for dep in $(cat "$file"); do
        case "$dep" in
            *:|\\|kernel/*) ;;
            *) echo "Unexpected privileged dependency $dep in $file" >&2; exit 1 ;;
        esac
    done
done
awk '
/^\./ { section=$1 }
(section==".kernel" || section==".user" || section==".dispatcher" || section==".board" || section==".issuer" || section==".runtime") && $NF ~ /[.]o$/ {
    obj=$NF
    sub(/^.*\//,"",obj)
    if (section==".kernel" && obj !~ /^(entry|enable|pages|mapping|dispatch|service|credit|fuel)[.]o$/ ||
        section==".user" && obj !~ /^(loader|transport)[.]o$/ ||
        section==".dispatcher" && obj!="scheduler.o" ||
        section==".runtime" && obj!="allowance.o" ||
        section==".issuer" && obj!="bootstrap.o" ||
        section==".board" && obj !~ /^(bootmap|platform|lease)[.]o$/) {
        print "Unexpected",obj,"in",section > "/dev/stderr"
        bad=1
    }
    found[obj]=section
}
END {
    if (bad || found["dispatch.o"]!=".kernel" || found["transport.o"]!=".user" ||
        found["loader.o"]!=".user" || found["scheduler.o"]!=".dispatcher") exit 1
    if (found["platform.o"] && (found["bootstrap.o"]!=".issuer" || found["allowance.o"]!=".runtime")) exit 1
    print "PASS native guest link map and privileged C dependencies"
}' "$image.map"
