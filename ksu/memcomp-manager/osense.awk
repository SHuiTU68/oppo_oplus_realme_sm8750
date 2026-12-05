# OSense profile filter for memcomp.
#
# Only the three memcomp-related bundles are touched, and only their single
# boolean "switch" item: true -> false.  Every other byte of the profile is
# preserved.  The resulting file is bind-mounted over the vendor profile so
# OSense never starts swap / dynamic zram / cMem reclaim against memcomp.
#
# Exit 1 means "not the profile shape this filter understands"; the caller
# must skip the mount instead of installing a partial edit.

BEGIN {
    supported["swap"] = 1
    supported["dynaZramConfig"] = 1
    supported["cMemConfig"] = 1
}

# Opening tag: remember the config name and how many times it appears.
index($0, "<config ") {
    line = $0
    sub(/^.*name="/, "", line)
    sub(/".*$/, "", line)
    section = line
    seen[section]++
}

# Closing tag ends the current section.
index($0, "</config>") {
    section = ""
}

# Inside a supported bundle: exactly one boolean switch, value true|false.
# "(section in supported)" is deliberate: supported[section] would create a
# new array element for every unrelated config and break the END check.
section != "" && (section in supported) && index($0, "<item ") {
    line = $0
    sub(/^.*name="/, "", line)
    sub(/".*$/, "", line)
    if (line == "switch" && index($0, "type=\"bool\"") && $0 ~ /value="(true|false)"/) {
        switches[section]++
        sub(/value="true"/, "value=\"false\"")
    }
}

{ print }

END {
    for (s in supported)
        if (seen[s] != 1 || switches[s] != 1)
            exit 1
}
