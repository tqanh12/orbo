import re, sys
for root in sys.argv[1:]:   # like build-tvos.yml: the compiler of the Intel machines gives up on the long table of texts
    p = root + '/Sources/Orbo/Loc.swift'; s = open(p).read()
    i = s.index('static let table: [String: [String: String]] = ['); j = s.index('\n    ]\n', i)
    a, b = s[i:j].split('\n', 1)
    b = re.sub(r'(?m)^        ("[^"]+"): (\[.*\]),?[ \t]*(//.*)?$', r'        t[\1] = \2', b)
    s = s[:i] + 'static let table: [String: [String: String]] = {\n        var t: [String: [String: String]] = [:]\n' + b + '\n        return t\n    }()\n' + s[j + 7:]
    k = s.index('table[key]?[lang] ??'); e = s.index('\n', k)
    parts = [x.strip() for x in s[k:e].split('??')]
    s = s[:k] + '\n        '.join(f'if let x: String = {x} {{ return x }}' for x in parts[:-1]) + '\n        return ' + parts[-1] + s[e:]
    open(p, 'w').write(s)
    p = root + '/Sources/Orbo/RootTabView.swift'; s = open(p).read(); s = s.replace('let w = width ?? 100 * app.posterScale', 'let w: CGFloat = width ?? (100 * app.posterScale)'); open(p, 'w').write(s)
    # the notifications sheet isn't used in this test
    p = root + '/Sources/Orbo/Notifier.swift'; s = open(p).read(); i = s.index('    var body: some View {', s.index('struct NotificationsSheet: View {')); j = s.index('\n    }\n', i); s = s[:i] + '    var body: some View { Text("-")' + s[j:]; open(p, 'w').write(s)
