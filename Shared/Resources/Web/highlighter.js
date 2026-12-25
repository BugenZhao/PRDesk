/**
 * Colors code for the diffs. Rust and Python are parsed by tree-sitter, and their names told apart
 * by the scopes of the file (a parameter is one wherever its function uses it), which is as near to
 * an editor's semantic highlighting as a file alone gets. Every other language, and those two where
 * WebAssembly is off (Lockdown Mode), go to highlight.js.
 *
 * It takes whole files: in a piece of one, a string or comment begun before it turns the rest inside
 * out. That takes a while for a long file, so it runs in a worker (`serve`), which is made of
 * highlight.js, `tree-sitter.js` and this file; the page has this file for `split` alone.
 */
self.codeColors = (() => {
  // In both queries a later pattern has the last word on a name, so the general ones come first.
  const queries = {
    rust: `
      [(line_comment) (block_comment)] @comment
      [(string_literal) (raw_string_literal) (char_literal)] @string
      (escape_sequence) @escape
      [(integer_literal) (float_literal) (boolean_literal)] @constant
      (lifetime) @label
      [(attribute_item) (inner_attribute_item)] @attribute
      [(primitive_type) (type_identifier)] @type
      (self) @self
      ["as" "async" "await" "break" "const" "continue" "dyn" "else" "enum" "extern" "fn" "for" "if"
       "impl" "in" "let" "loop" "match" "mod" "move" "pub" "ref" "return" "static" "struct" "trait"
       "type" "union" "unsafe" "use" "where" "while" "yield" "macro_rules!"
       (crate) (super) (mutable_specifier) (visibility_modifier)] @keyword

      [(identifier) (shorthand_field_identifier)] @name
      (field_identifier) @is.field
      (scoped_identifier name: (identifier) @is.member)
      (scoped_identifier path: (identifier) @is.path)
      (scoped_type_identifier path: (identifier) @is.path)
      (scoped_identifier path: (scoped_identifier name: (identifier) @is.path))
      (scoped_type_identifier path: (scoped_identifier name: (identifier) @is.path))
      (scoped_use_list path: (identifier) @is.path)
      (scoped_use_list path: (scoped_identifier name: (identifier) @is.path))
      (use_declaration argument: (scoped_identifier name: (identifier) @is.import))
      (use_list (identifier) @is.import)
      (use_list (scoped_identifier name: (identifier) @is.import))
      (use_as_clause alias: (identifier) @is.import)
      (call_expression function: [
        (identifier) @is.call
        (scoped_identifier name: (identifier) @is.call)
        (field_expression field: (field_identifier) @is.function)])
      (generic_function function: [
        (identifier) @is.call
        (scoped_identifier name: (identifier) @is.call)
        (field_expression field: (field_identifier) @is.function)])
      (tuple_struct_pattern type: [
        (identifier) @is.call
        (scoped_identifier name: (identifier) @is.call)])
      (enum_variant name: (identifier) @is.constant)
      (function_item name: (identifier) @is.function)
      (function_signature_item name: (identifier) @is.function)
      (macro_definition name: (identifier) @is.function)
      (macro_invocation macro: [
        (identifier) @is.function
        (scoped_identifier name: (identifier) @is.function)] "!" @function)
      (const_item name: (identifier) @is.constant)
      (static_item name: (identifier) @is.constant)
      (mod_item name: (identifier) @is.module)
      (attribute_item (attribute (token_tree (identifier) @is.attribute)))

      (token_tree) @tokens
      (parameter pattern: (_) @binds.parameter)
      (closure_parameters) @binds.parameter
      (let_declaration pattern: (_) @binds.let)
      (let_condition pattern: (_) @binds.let)
      (match_arm pattern: (_) @binds.local)
      (for_expression pattern: (_) @binds.local)
      [(function_item) (closure_expression) (block) (match_arm) (for_expression) (if_expression)
       (while_expression)] @scope`,
    python: `
      (comment) @comment
      (string) @string
      (escape_sequence) @escape
      (interpolation) @plain
      (interpolation "{" @escape "}" @escape)
      [(integer) (float) (true) (false) (none)] @constant
      ["as" "assert" "async" "await" "break" "class" "continue" "def" "del" "elif" "else" "except"
       "finally" "for" "from" "global" "if" "import" "lambda" "nonlocal" "pass" "raise" "return" "try"
       "while" "with" "yield" "and" "in" "is" "not" "or" "match" "case" "not in" "is not"] @keyword

      (identifier) @name
      (attribute attribute: (identifier) @is.field)
      (keyword_argument name: (identifier) @is.parameter)
      (type [
        (identifier) @is.type
        (generic_type (identifier) @is.type)
        (attribute attribute: (identifier) @is.type)
        (subscript [(identifier) @is.type (attribute attribute: (identifier) @is.type)])
        (binary_operator (identifier) @is.type)])
      (call function: (identifier) @is.call)
      (call function: (attribute attribute: (identifier) @is.method))
      (decorator [
        (identifier) @is.function
        (attribute attribute: (identifier) @is.function)
        (call function: (identifier) @is.function)
        (call function: (attribute attribute: (identifier) @is.function))])
      (function_definition name: (identifier) @is.function)
      (class_definition name: (identifier) @is.type)
      (import_statement name: [
        (dotted_name (identifier) @is.module)
        (aliased_import name: (dotted_name (identifier) @is.module) alias: (identifier) @is.module)])
      (import_from_statement module_name: (dotted_name (identifier) @is.module))
      (import_from_statement name: [
        (dotted_name (identifier) @is.import)
        (aliased_import name: (dotted_name (identifier) @is.import) alias: (identifier) @is.import)])

      (parameters [
        (identifier) @is.defined.parameter
        (default_parameter name: (identifier) @is.defined.parameter)
        (typed_parameter . (identifier) @is.defined.parameter)
        (typed_default_parameter name: (identifier) @is.defined.parameter)
        (list_splat_pattern (identifier) @is.defined.parameter)
        (dictionary_splat_pattern (identifier) @is.defined.parameter)
        (typed_parameter (list_splat_pattern (identifier) @is.defined.parameter))
        (typed_parameter (dictionary_splat_pattern (identifier) @is.defined.parameter))])
      (assignment left: [
        (identifier) @is.defined.local
        (pattern_list (identifier) @is.defined.local)])
      (named_expression name: (identifier) @is.defined.local)
      (as_pattern_target (identifier) @is.defined.local)
      (lambda_parameters) @binds.parameter
      (for_statement left: (_) @binds.local)
      (for_in_clause left: (_) @binds.local)
      [(function_definition) (lambda) (list_comprehension) (generator_expression)
       (dictionary_comprehension) (set_comprehension)] @scope`,
  };

  /** The colors as classes: highlight.js's own where it has one, `detail.css` has them all. */
  const classes = {
    comment: "hljs-comment", string: "hljs-string", escape: "hljs-string code-escape", constant: "hljs-number",
    keyword: "hljs-keyword", attribute: "hljs-meta", function: "hljs-title", type: "code-type",
    parameter: "code-parameter", label: "code-label", self: "hljs-variable language_",
  };

  const pythonTypes = new Set(["int", "str", "float", "bool", "bytes", "dict", "list", "set", "tuple", "type", "object",
    "frozenset", "complex", "bytearray"]);
  const pythonFunctions = new Set(["abs", "all", "any", "callable", "delattr", "dir", "enumerate", "filter", "format", "getattr",
    "hasattr", "hash", "id", "input", "isinstance", "issubclass", "iter", "len", "map", "max", "min", "next", "open", "ord", "print",
    "range", "repr", "reversed", "round", "setattr", "sorted", "sum", "super", "vars", "zip"]);

  /** What a name's case says it is: both languages keep to it. A single capital is a type's. */
  function byCase(word) {
    if (!/^_*[A-Z]/.test(word)) return null;
    return /^_*[A-Z][A-Z0-9_]+$/.test(word) ? "constant" : "type";
  }

  /** The names defined in the scopes of a file, each from a place on. */
  class Scopes {
    constructor(ranges) {
      this.all = [{ start: -1, end: Infinity, names: new Map(), outer: null }];
      let inner = this.all[0];
      for (const [start, end] of ranges.sort((a, b) => a[0] - b[0] || b[1] - a[1])) {
        while (inner.end <= start) inner = inner.outer;
        inner = { start, end, names: new Map(), outer: inner };
        this.all.push(inner);
      }
    }

    at(place) {
      let low = 0, high = this.all.length - 1;
      while (low < high) {
        const middle = (low + high + 1) >> 1;
        if (this.all[middle].start <= place) low = middle; else high = middle - 1;
      }
      let scope = this.all[low];
      while (scope.end <= place) scope = scope.outer;
      return scope;
    }

    define(word, kind, place, from) {
      const { names } = this.at(place);
      if (!names.has(word)) names.set(word, []);
      names.get(word).push({ kind, from });
    }

    find(word, place) {
      for (let scope = this.at(place); scope; scope = scope.outer) {
        const found = scope.names.get(word)?.findLast(({ from }) => from <= place);
        if (found) return found.kind;
      }
      return null;
    }
  }

  /** What to color in a parsed file, as `[start, end, color]`. */
  function colorsIn(tree, text, query, language) {
    const colors = [], names = [], binders = [], scopes = [], tokens = [];
    /** What the syntax around a name says of it, by where it starts. */
    const kinds = new Map();
    for (const { name: capture, node } of query.captures(tree.rootNode)) {
      const start = node.startIndex, end = node.endIndex;
      if (capture === "name") names.push([start, end]);
      else if (capture.startsWith("is.")) kinds.set(start, { end, kind: capture.slice(3) });
      else if (capture === "scope") scopes.push([start, end]);
      else if (capture === "tokens") tokens.push([start, end]);
      else if (capture === "binds.let") binders.push({ start, end, kind: "local", from: node.parent.endIndex });
      else if (capture.startsWith("binds.")) binders.push({ start, end, kind: capture.slice(6), from: start });
      else colors.push([start, end, capture]);
    }

    const defined = new Scopes(scopes);
    const definitions = new Map();
    const define = (start, end, kind, from) => {
      definitions.set(start, kind);
      defined.define(text.slice(start, end), kind, start, from);
    };
    // Patterns define every name in them that isn't a type, a constant or a path.
    const within = [];
    let next = 0;
    for (const [start, end] of names) {
      while (next < binders.length && binders[next].start <= start) within.push(binders[next++]);
      while (within.length && within.at(-1).end <= start) within.pop();
      const kind = kinds.get(start)?.kind;
      // Python's count in the whole function, wherever they are in it.
      if (kind?.startsWith("defined.")) define(start, end, kind.slice(8), -1);
      else if (!kind && within.length && !byCase(text.slice(start, end))) {
        // A `let` counts from its end on: the name in its value is still the one before.
        define(start, end, within.at(-1).kind, within.at(-1).from);
      }
    }

    // What the file itself has, at any level: a function passed by name is one.
    const declared = new Map();
    for (const [start, { end, kind }] of kinds) {
      const word = text.slice(start, end);
      if (kind === "import") { if (language === "rust" && !byCase(word) && !declared.has(word)) declared.set(word, "function"); }
      else if (kind === "function" ? text[end] !== "!" : kind === "constant" || kind === "module") declared.set(word, kind);
    }

    const inRust = (word, start, end, kind, inMacro) => {
      switch (kind) {
      case "path": return byCase(word);
      case "call": return byCase(word) ? "constant" : defined.find(word, start) ?? "function";
      case "member": return byCase(word) ? "constant" : "function";
      case "import": return byCase(word);
      }
      if (kind) return kind;
      // A macro's arguments are only tokens.
      if (inMacro) {
        const isMember = text.startsWith("::", start - 2);
        if (text.startsWith("::", end)) return byCase(word);
        if (text[start - 1] === "." && text[start - 2] !== ".") return text[end] === "(" ? "function" : null;
        if (isMember || text[end] === "(") return byCase(word) ? "constant" : isMember ? "function" : defined.find(word, start) ?? "function";
        if (text[end] === "!" && text[end + 1] !== "=") return "function";
      }
      return defined.find(word, start) ?? declared.get(word) ?? (word === "None" ? "constant" : byCase(word));
    };
    const inPython = (word, start, kind) => {
      if (word === "self" || word === "cls") return null;
      switch (kind) {
      case "method": return byCase(word) === "type" ? "type" : "function";
      case "call": return defined.find(word, start) === "parameter" ? "parameter" : pythonTypes.has(word) ? "type" : byCase(word) ?? "function";
      case "import": case "field": return byCase(word);
      }
      if (kind) return kind;
      const found = defined.find(word, start);
      if (found === "parameter") return found;
      if (found) return byCase(word);
      return pythonTypes.has(word) ? "type" : pythonFunctions.has(word) ? "function" : declared.get(word) ?? byCase(word);
    };

    let token = 0, macroEnd = 0;
    for (const [start, end] of names) {
      while (token < tokens.length && tokens[token][0] <= start) macroEnd = Math.max(macroEnd, tokens[token++][1]);
      const word = text.slice(start, end);
      const kind = kinds.get(start)?.kind;
      kinds.delete(start);
      const color = definitions.get(start) === "parameter" && word !== "self" && word !== "cls" ? "parameter"
        : definitions.has(start) ? (language === "python" ? byCase(word) : null)
        : language === "rust" ? inRust(word, start, end, kind, start < macroEnd) : inPython(word, start, kind);
      if (color) colors.push([start, end, color]);
    }
    for (const [start, { end, kind }] of kinds) colors.push([start, end, kind]);
    return colors;
  }

  const entities = { "&": "&amp;", "<": "&lt;", ">": "&gt;" };

  /** The text as HTML, colored; where colors are within each other, the inner one shows. */
  function paint(text, colors) {
    const names = [null, ...Object.keys(classes)];
    const numbers = new Map(names.map((name, number) => [name, number]));
    const painted = new Uint8Array(text.length);
    colors.sort((a, b) => b[1] - b[0] - (a[1] - a[0]));
    for (const [start, end, color] of colors) {
      // A doc comment's node has the line break after it, which would leave an empty span before
      // the next line's indentation.
      painted.fill(numbers.get(color) ?? 0, start, text[end - 1] === "\n" ? end - 1 : end);
    }
    const parts = [];
    for (let start = 0, end; start < text.length; start = end) {
      end = start + 1;
      while (end < text.length && painted[end] === painted[start]) end++;
      const part = text.slice(start, end).replace(/[&<>]/g, (character) => entities[character]);
      parts.push(painted[start] ? `<span class="${classes[names[painted[start]]]}">${part}</span>` : part);
    }
    return parts.join("");
  }

  /**
   * Splits highlighted HTML into lines, closing and reopening spans across line breaks; also the
   * line breaks within a string (`stringBreaks`), by the index of the line before each.
   */
  function split(html) {
    const lines = [];
    const stringBreaks = [];
    const open = [];
    let line = "";
    for (const token of html.match(/<span[^>]*>|<\/span>|\n|[^<\n]+/g) || []) {
      if (token === "\n") {
        lines.push(line + "</span>".repeat(open.length));
        line = open.join("");
        if (open.some((span) => span.includes("hljs-string"))) stringBreaks.push(lines.length - 1);
      } else {
        if (token.startsWith("<span")) open.push(token);
        else if (token === "</span>") open.pop();
        line += token;
      }
    }
    lines.push(line + "</span>".repeat(open.length));
    return { lines, stringBreaks };
  }

  /**
   * The worker's side: the first message has the parser and the grammars (`runtime`, `rust`,
   * `python`: WebAssembly in base64), each one after it a file's texts to color, answered in turn
   * with their lines (`split`), or null for one that can't be.
   */
  function serve() {
    let modules = null;
    let runtime = null;
    const grammars = new Map();
    const bytes = (base64) => Uint8Array.from(atob(base64), (character) => character.charCodeAt(0));

    const grammar = (language) => {
      if (!grammars.has(language)) {
        grammars.set(language, (async () => {
          runtime ??= TreeSitter.Parser.init({ wasmBinary: bytes(modules.runtime) });
          await runtime;
          const loaded = await TreeSitter.Language.load(bytes(modules[language]));
          const parser = new TreeSitter.Parser();
          parser.setLanguage(loaded);
          return { parser, query: new TreeSitter.Query(loaded, queries[language]) };
        })().catch((error) => {
          console.error(`Coloring ${language} without its grammar:`, error);
          return null;
        }));
      }
      return grammars.get(language);
    };

    const color = async (text, language) => {
      const parsed = queries[language] && await grammar(language);
      if (!parsed) return split(hljs.highlight(text, { language, ignoreIllegals: true }).value);
      const tree = parsed.parser.parse(text);
      try {
        return split(paint(text, colorsIn(tree, text, parsed.query, language)));
      } finally {
        tree.delete();
      }
    };

    let queue = Promise.resolve();
    addEventListener("message", ({ data }) => {
      if (data.modules) { modules = data.modules; return; }
      queue = queue.then(async () => {
        const sides = [];
        for (const text of data.texts) {
          try {
            sides.push(text === null ? null : await color(text, data.language));
          } catch (error) {
            console.error("Coloring a file failed:", error);
            sides.push(null);
          }
        }
        postMessage({ id: data.id, sides });
      });
    });
  }

  return { split, serve };
})();
