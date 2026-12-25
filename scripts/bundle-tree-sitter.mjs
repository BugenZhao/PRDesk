// Puts tree-sitter into `Shared/Resources/Web/` from its npm packages: its runtime as one script for
// a worker without modules (`tree-sitter.js`), and the runtime's and the grammars' WebAssembly:
//
//   npm pack web-tree-sitter@0.27.3 tree-sitter-rust@0.24.0 tree-sitter-python@0.25.0
//   for p in web-tree-sitter tree-sitter-rust tree-sitter-python; do mkdir $p && tar xzf $p-*.tgz -C $p; done
//   node scripts/bundle-tree-sitter.mjs .
//
// A grammar's new version may name its nodes anew: the queries in `highlighter.js` go by them.
import { copyFileSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = process.argv[2];
const web = fileURLToPath(new URL("../Shared/Resources/Web/", import.meta.url));
const packaged = (name, file) => join(root, name, "package", file);
const version = (name) => `${name} ${JSON.parse(readFileSync(packaged(name, "package.json"), "utf8")).version}`;

const names = ["web-tree-sitter", "tree-sitter-rust", "tree-sitter-python"];
for (const name of names) copyFileSync(packaged(name, `${name}.wasm`), join(web, `${name}.wasm`));
const source = readFileSync(packaged("web-tree-sitter", "web-tree-sitter.cjs"), "utf8").replace(/^\/\/# sourceMappingURL=.*$/gm, "");
writeFileSync(join(web, "tree-sitter.js"), `/* ${names.map(version).join(", ")} (https://github.com/tree-sitter). MIT: tree-sitter.LICENSE.
   Made by scripts/bundle-tree-sitter.mjs. */
self.TreeSitter = (() => {
const module = { exports: {} };
((module, exports) => {
${source.trimEnd()}
})(module, module.exports);
return module.exports;
})();
`);
