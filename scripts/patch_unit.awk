# Pure POSIX awk systemd unit patcher (zero Python dependency on Gen5W_L head unit).
# Variables (pass via -v):
#   default_deps_no=1            Set DefaultDependencies=no in [Unit]
#   set_after="a b"              Replace After= in [Unit] (use "__CLEAR__" to remove)
#   add_after="a b"              Append tokens to After= in [Unit]
#   add_wants="a b"              Append tokens to Wants= in [Unit]
#   remove_before="a b"          Remove space-separated tokens from Before= in [Unit]
#   condition_path="!/path"      Add ConditionPathExists= in [Unit]
#   nice="15"                    Set Nice= in [Service]
#   remove_exec_pre="substr"     Remove ExecStartPre= lines containing substr
#   remove_exec_post="substr"    Remove ExecStartPost= lines containing substr
#   add_exec_pre="cmd"           Prepend ExecStartPre= before first ExecStartPre=/ExecStart=

function trim(s) {
    sub(/^[ \t\r]+/, "", s)
    sub(/[ \t\r]+$/, "", s)
    return s
}

function append_unique(existing, to_add,    n1, a1, n2, a2, i, j, found, out) {
    n1 = split(existing, a1, /[ \t]+/)
    n2 = split(to_add, a2, /[ \t]+/)
    out = ""
    for (i = 1; i <= n1; i++) {
        if (a1[i] != "") out = (out == "" ? a1[i] : out " " a1[i])
    }
    for (i = 1; i <= n2; i++) {
        if (a2[i] == "") continue
        found = 0
        for (j = 1; j <= n1; j++) {
            if (a1[j] == a2[i]) { found = 1; break }
        }
        if (!found) out = (out == "" ? a2[i] : out " " a2[i])
    }
    return out
}

function remove_tokens(existing, to_rem,    n1, a1, n2, a2, i, j, drop, out) {
    n1 = split(existing, a1, /[ \t]+/)
    n2 = split(to_rem, a2, /[ \t]+/)
    out = ""
    for (i = 1; i <= n1; i++) {
        if (a1[i] == "") continue
        drop = 0
        for (j = 1; j <= n2; j++) {
            if (a1[i] == a2[j]) { drop = 1; break }
        }
        if (!drop) out = (out == "" ? a1[i] : out " " a1[i])
    }
    return out
}

function flush_section(sec) {
    if (sec == "Unit") {
        if (default_deps_no == "1" && !has_default_deps)
            print "DefaultDependencies=no"
        if (condition_path != "" && !has_cond)
            print "ConditionPathExists=" condition_path
        if (set_after != "" && !has_after) {
            if (set_after != "__CLEAR__") print "After=" set_after
        } else if (add_after != "" && !has_after) {
            print "After=" add_after
        }
        if (add_wants != "" && !has_wants)
            print "Wants=" add_wants
    } else if (sec == "Service") {
        if (add_exec_pre != "" && !added_pre) {
            print "ExecStartPre=" add_exec_pre
            added_pre = 1
        }
        if (nice != "" && !has_nice)
            print "Nice=" nice
    }
}

BEGIN { section = "" }

{
    sub(/\r$/, "", $0)
    s = trim($0)
    if (s ~ /^\[.*\]$/) {
        if (section != "") flush_section(section)
        section = substr(s, 2, length(s) - 2)
        has_default_deps = 0
        has_cond = 0
        has_after = 0
        has_wants = 0
        has_nice = 0
        added_pre = 0
        print $0
        next
    }

    if (section == "Unit") {
        if (s ~ /^DefaultDependencies=/) {
            has_default_deps = 1
            if (default_deps_no == "1") { print "DefaultDependencies=no"; next }
        }
        if (condition_path != "" && s ~ /^ConditionPathExists=/ && index(s, condition_path) > 0) {
            has_cond = 1
        }
        if (s ~ /^After=/) {
            has_after = 1
            if (set_after != "") {
                if (set_after != "__CLEAR__") print "After=" set_after
                next
            }
            if (add_after != "") {
                val = trim(substr(s, 7))
                print "After=" append_unique(val, add_after)
                next
            }
        }
        if (s ~ /^Wants=/ && add_wants != "") {
            has_wants = 1
            val = trim(substr(s, 7))
            print "Wants=" append_unique(val, add_wants)
            next
        }
        if (s ~ /^Before=/ && remove_before != "") {
            val = trim(substr(s, 8))
            kept = remove_tokens(val, remove_before)
            if (kept != "") print "Before=" kept
            next
        }
    }

    if (section == "Service") {
        if (s ~ /^Nice=/) {
            has_nice = 1
            if (nice != "") { print "Nice=" nice; next }
        }
        if (remove_exec_pre != "" && s ~ /^ExecStartPre=/ && index(s, remove_exec_pre) > 0) {
            next
        }
        if (remove_exec_post != "" && s ~ /^ExecStartPost=/ && index(s, remove_exec_post) > 0) {
            next
        }
        if (add_exec_pre != "" && !added_pre && (s ~ /^ExecStart=/ || s ~ /^ExecStartPre=/)) {
            print "ExecStartPre=" add_exec_pre
            added_pre = 1
        }
    }

    print $0
}

END {
    if (section != "") flush_section(section)
}
