# Quote-aware shell tokenizer shared by destructive-command-gate.sh and pre-commit-gate.sh.
# Prints one line per simple command: words joined by \037, a newline inside a word as \036.
# Separators: ; | & ( ) newline. Quoted text and $(...)/`...` stay inside one word.
# Heredoc bodies are skipped. A # starting a word begins a comment.
#   -v PAREN=1   also print each unquoted ( and ) on its own line, so a caller can follow subshells
#   -v SUBS=1    also print the source of each $( ) or `...` the shell would run, as \035 and the text,
#                before the command it sits in; and write a quoted or escaped $ as \034, ` as \033, so
#                a caller can tell them from live ones
#   -v ZR=1      the zsh reading: a heredoc inside $( ) is not ended by `EOF)`
# The last line is \035\035END, or \035\035OPEN when the text ends inside a quote or $( ). Commands can
# be hidden in the second case, and awk failed if neither is there: a caller must block on both.
BEGIN { GS = sprintf("%c", 29); LITD = sprintf("%c", 28); LITB = sprintf("%c", 27); US = sprintf("%c", 31); NL = sprintf("%c", 30); SQ = sprintf("%c", 39); st = 0; sp = 0; word = ""; inw = 0; seg = ""; hd = ""; hds = 0; phd = ""; phds = 0; nskip = 0; replay = 0; cap = 0; raw = ""; rs = 1; bt = 0; btr = ""; btend = 0 }
function lit(ch) { return !SUBS ? ch : ch == "$" ? LITD : ch == "`" ? LITB : ch }
function emit(text) { if (SUBS && !cap) print GS text }
# Index of the next ` at or after k that no backslash escapes; 0 if none.
function btclose(line, k, n,    ch) {
    for (; k <= n; k++) { ch = substr(line, k, 1); if (ch == "\\") k++; else if (ch == "`") return k }
    return 0
}
# The command inside `...`: there \ only escapes $, ` and \.
function btsource(text,    r, k, ch) {
    if (index(text, "\\") == 0) return text
    r = ""
    for (k = 1; k <= length(text); k++) {
        ch = substr(text, k, 1)
        if (ch == "\\" && substr(text, k + 1, 1) ~ /[$`\\]/) { k++; ch = substr(text, k, 1) }
        r = r ch
    }
    return r
}
# A ` opens at i. Its command ends on this line (returns where) or on a later one (returns 0).
function btopen(line, i, n,    j) {
    j = btclose(line, i + 1, n)
    if (j > 0) { emit(btsource(substr(line, i + 1, j - i - 1))); btend = j }
    else { bt = 1; btr = substr(line, i + 1) NL }
    return j
}
function subopen(back, line, i) {
    sp++; stk[sp] = back; pd[sp] = 0; ari[sp] = (substr(line, i + 2, 1) == "(")
    if (SUBS && !cap && !bt && i > btend) { cap = sp; raw = ""; rs = i + 2 }
}
function endword() { if (inw) seg = (seg == "" ? word : seg US word); word = ""; inw = 0 }
function endseg() { endword(); if (seg != "") print seg; seg = "" }
function paren(p) { endseg(); if (PAREN) print p }
# Index of the } closing a ${ at k (k = first char inside), skipping quotes and nested ${ }; 0 if none.
function bend(line, k, n,    d, q, ch) {
    d = 1; q = 0
    for (; k <= n; k++) {
        ch = substr(line, k, 1)
        if (q == 1) { if (ch == SQ) q = 0; continue }
        if (q == 2) { if (ch == "\\") { k++; continue }; if (ch == "\"") q = 0; continue }
        if (ch == "\\") { k++; continue }
        if (ch == SQ) q = 1
        else if (ch == "\"") q = 2
        else if (ch == "$" && substr(line, k + 1, 1) == "{") { d++; k++ }
        else if (ch == "}") { d--; if (d == 0) return k }
    }
    return 0
}
function scan(line,    t, n, i, c, j, s, d, ch, q, cont, esc) {
    if (hd != "") {
        t = line; if (hds) sub(/^\t+/, "", t)
        if (t == hd) { if (cap) raw = raw line NL; hd = ""; nskip = 0; return }
        # bash also ends a heredoc opened inside $( ) at `EOF)`; the rest of that line is code.
        # zsh does not (ZR=1 is that reading; check_string runs both and blocks if either blocks).
        if (!ZR && sp > 0 && substr(t, 1, length(hd) + 1) == hd ")") { if (cap) raw = raw hd NL; line = substr(t, length(hd) + 1); hd = ""; nskip = 0 }
        else { if (cap) raw = raw line NL; skipped[++nskip] = line; return }
    }
    n = length(line); i = 1; cont = 0; esc = 0; rs = 1; btend = 0
    if (bt) {
        j = btclose(line, 1, n)
        if (j > 0) { bt = 0; emit(btsource(btr substr(line, 1, j - 1))); btend = j } else btr = btr line NL
    }
    while (i <= n) {
        c = substr(line, i, 1)
        if (st == 1) { if (c == SQ) st = 0; else word = word lit(c); i++; continue }
        if (st == 3) {   # $'...', where \' does not close
            if (c == "\\" && i < n) {
                ch = substr(line, i + 1, 1)
                word = word (ch == "n" ? NL : ch == "t" ? "\t" : ch ~ /["'\\]/ ? ch : "\\" ch); i += 2; continue
            }
            if (c == SQ) st = 0; else word = word lit(c)
            i++; continue
        }
        if (st == 2) {
            if (c == "\\" && i < n) { word = word lit(substr(line, i + 1, 1)); i += 2; continue }
            if (c == "\\") { cont = 1; i++; continue }
            if (c == "`" && !bt && i > btend) btopen(line, i, n)
            if (c == "$" && substr(line, i + 1, 1) == "(") { subopen(2, line, i); st = 0; word = word "$("; i += 2; continue }
            if (c == "\"") st = 0; else word = word c
            i++; continue
        }
        if (c == "\\") { if (i < n) { word = word lit(substr(line, i + 1, 1)); inw = 1 } else cont = 1; i += 2; esc = i; continue }
        if (c == "$" && substr(line, i + 1, 1) == SQ) { st = 3; inw = 1; i += 2; continue }
        if (c == SQ) { st = 1; inw = 1; i++; continue }
        if (c == "\"") { st = 2; inw = 1; i++; continue }
        # $[ … ] (old arithmetic) and ${ … } are copied whole, so a << inside is never a heredoc. The
        # closing } is found past quotes and nested ${ } (${BODY:-'{}'}); a ${ cmd; } (bash 5.3
        # funsub) or a span with no closer is tokenized normally instead.
        if (c == "$" && substr(line, i + 1, 1) == "[") {
            j = index(substr(line, i + 2), "]")
            if (j > 0 && substr(line, i, j + 2) !~ /["'\\]/) { if (substr(line, i, j + 2) ~ /`|\$\(/) emit(substr(line, i + 2, j - 1)); word = word substr(line, i, j + 2); inw = 1; i += j + 2; continue }
        }
        if (c == "$" && substr(line, i + 1, 1) == "{" && substr(line, i + 2, 1) !~ /[ \t|]/) {
            j = bend(line, i + 2, n)
            if (j > 0) { if (substr(line, i, j - i + 1) ~ /`|\$\(/) emit(substr(line, i + 2, j - i - 2)); word = word substr(line, i, j - i + 1); inw = 1; i = j + 1; continue }
        }
        if (c == "$" && substr(line, i + 1, 1) == "(") { subopen(0, line, i); word = word "$("; inw = 1; i += 2; continue }
        if (c == "`") {
            inw = 1
            if (bt || i <= btend) { word = word c; i++; continue }   # the end of one from an earlier line
            j = btopen(line, i, n)
            if (j == 0) { word = word substr(line, i); i = n + 1 } else { word = word substr(line, i, j - i + 1); i = j + 1 }
            continue
        }
        if (c == "<" && substr(line, i, 3) == "<<<") { if (sp == 0) { endword(); word = "<<<"; inw = 1 } else word = word "<<<"; i += 3; continue }
        # Inside $(( )) or (( )) a << is a shift, not a heredoc. A plain $( ) is NOT arithmetic: the
        # commit idiom git commit -m "$(cat <<'EOF' … EOF)" must still register its heredoc.
        if (c == "(" && substr(line, i + 1, 1) == "(" && sp == 0) { ar++; paren("("); paren("("); i += 2; continue }
        if (c == ")" && substr(line, i + 1, 1) == ")" && ar > 0 && sp == 0) { ar--; paren(")"); paren(")"); i += 2; continue }
        if (c == "<" && substr(line, i + 1, 1) == "<" && (replay || ar > 0 || (sp > 0 && ari[sp]))) { word = word "<<"; inw = 1; i += 2; continue }
        if (c == "<" && substr(line, i + 1, 1) == "<") {
            if (sp == 0) endword()
            j = i + 2; s = 0
            if (substr(line, j, 1) == "-") { s = 1; j++ }
            while (substr(line, j, 1) ~ /[ \t]/) j++
            d = ""; q = ""
            while (j <= n) {
                ch = substr(line, j, 1)
                if (q != "") { if (ch == q) q = ""; else d = d ch; j++; continue }
                if (ch ~ /[ \t;|&)<>]/) break
                if (ch == SQ || ch == "\"") q = ch
                else if (ch != "\\") d = d ch
                j++
            }
            if (d != "") { phd = d; phds = s }
            i = j; continue
        }
        if (sp > 0) {
            if (c == "#" && !ari[sp] && i != esc && (i == 1 || substr(line, i - 1, 1) ~ /[ \t;|&()]/)) break
            if (c == "(") pd[sp]++
            else if (c == ")") { if (pd[sp] > 0) pd[sp]--; else { if (cap == sp) { cap = 0; emit(raw substr(line, rs, i - rs)) } st = stk[sp]; sp-- } }
            word = word c; inw = 1; i++; continue
        }
        if (c == " " || c == "\t") { endword(); i++; continue }
        if (c == ">" || c == "<") { if (inw && word !~ /^[0-9]+$/ && word !~ /[<>]$/) endword(); word = word c; inw = 1; i++; continue }
        if ((c == "&" || c == "|") && word ~ /[<>]$/) { word = word c; i++; continue }
        if (c == "(" || c == ")") { paren(c); i++; continue }
        if (c == ";" || c == "|" || c == "&") { endseg(); i++; continue }
        if (c == "#" && !inw) break
        word = word c; inw = 1; i++
    }
    if (cap) raw = raw substr(line, rs) NL
    if (st == 0 && sp == 0) ar = 0   # ((cd a && make) || x) closes with single ), not ))
    if (phd != "") { hd = phd; hds = phds; phd = "" }
    if (st != 0 || sp > 0 || cont) { if (!cont) word = word (sp > 0 ? " " : NL); return }
    endseg()
}
{ scan($0) }
END {
    # Read before the replay below, which can leave a quote open that is only text in a heredoc.
    open = (st != 0 || sp > 0)
    # A heredoc still open here never met its closing line, so the "delimiter" may be a shift
    # (`let x=1<<2`) and the lines after it real commands. Read them as commands, so a malformed
    # heredoc cannot hide the rest of the call. Not in the zsh reading, where a body that bash ends
    # at `EOF)` is often still open.
    if (hd != "" && !ZR) { hd = ""; replay = 1; for (k = 1; k <= nskip; k++) scan(skipped[k]) }
    endseg()
    print GS GS (open ? "OPEN" : "END")
}
