# 只把 OSense 的三个策略开关从 true 改成 false，其余字节原样输出。
# 输入：/my_stock/etc/extension/sys_osense_memory_config.xml
# 输出：模块内 system/my_stock/... 副本，交给 NoMount 元模块注入。
BEGIN {
    supported["swap"] = 1
    supported["dynaZramConfig"] = 1
    supported["cMemConfig"] = 1
}

/<config / {
    line = $0
    sub(/^.*<config[[:space:]]+name="/, "", line)
    sub(/".*$/, "", line)
    section = line
    if (section in supported)
        seen[section]++
}

section != "" && (section in supported) && index($0, "<item ") {
    if (index($0, "name=\"switch\"") && index($0, "type=\"bool\"")) {
        items[section]++
        if (index($0, "value=\"true\""))
            sub(/value="true"/, "value=\"false\"")
    }
}

/<\/config>/ { section = "" }

{ print }

END {
    for (s in supported)
        if (seen[s] != 1 || items[s] != 1)
            exit 1
}
