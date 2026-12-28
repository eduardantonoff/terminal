// Extend Prism's shell grammar for tools outside its built-in executable list.
// Greedy matching anchors command positions to the source, not to token fragments.
Prism.languages.insertBefore('bash', 'operator', {
    'command-name': {
        pattern: /(^[ \t]*|[;&|][ \t]*)[\w./~+-]+(?=$|[\s;|&<>])/m,
        lookbehind: true,
        greedy: true,
        alias: 'function'
    }
});
Prism.languages.insertBefore('bash', 'parameter', {
    'long-option': {
        pattern: /(^|\s)--[\w]+(?:-[\w]+)+(?=[=\s]|$)/,
        lookbehind: true,
        alias: 'variable'
    }
});

// Return UTF-16 offsets directly to TextKit. No DOM, HTML conversion or evaluation of source.
function sourceTokens(language, source) {
    const grammar = Prism.languages[language];
    if (!grammar || !Object.prototype.hasOwnProperty.call(Prism.languages, language)) return [];
    const tones = {
        comment: 1, prolog: 1, doctype: 1, keyword: 2, atrule: 2, directive: 2,
        function: 3, 'function-name': 3, property: 3, key: 3, tag: 3, selector: 3,
        string: 4, char: 4, regex: 4, 'attr-value': 4, url: 4, code: 4,
        number: 5, boolean: 5, constant: 5, null: 5, symbol: 5,
        'class-name': 6, builtin: 6, 'attr-name': 6, title: 6, type: 6,
        decorator: 7, annotation: 7, variable: 7, important: 7, operator: 8
    };
    let offset = 0;
    const spans = [];
    function walk(value, tone) {
        if (typeof value === 'string') {
            if (tone && value.length) spans.push(offset, value.length, tone);
            offset += value.length;
        } else if (Array.isArray(value)) {
            for (const part of value) walk(part, tone);
        } else {
            walk(value.content, tones[value.type] || tones[value.alias] || tone);
        }
    }
    walk(Prism.tokenize(source, grammar), 0);
    return offset === source.length ? spans : [];
}
