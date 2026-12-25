// Makes `Shared/Resources/Web/vscode-diff.js` from the npm package of the same name, in one file
// for a page without modules:
//
//   npm pack vscode-diff@3.0.1 && tar xzf vscode-diff-3.0.1.tgz
//   node scripts/bundle-vscode-diff.mjs package > Shared/Resources/Web/vscode-diff.js
//
// Only what VS Code's own differ needs of it (not the older one beside it), as it is but for the
// source map comments.
import { readFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";

const root = process.argv[2];
const { name, version, homepage } = JSON.parse(readFileSync(join(root, "package.json"), "utf8"));
const modules = new Map();

function add(path) {
  const id = relative(root, path);
  if (modules.has(id)) return id;
  modules.set(id, null);
  const source = readFileSync(path, "utf8")
    .replace(/^\/\/# sourceMappingURL=.*$/gm, "")
    .replace(/\brequire\("(\.[^"]+)"\)/g, (_, to) => {
      const file = join(dirname(path), to);
      return `require("${add(file.endsWith(".js") ? file : `${file}.js`)}")`;
    });
  modules.set(id, source.trimEnd());
  return id;
}

const entry = add(join(root, "dist/vs/editor/common/diff/defaultLinesDiffComputer/defaultLinesDiffComputer.js"));
const body = [...modules].map(([id, source]) => `${JSON.stringify(id)}(module, exports, require) {\n${source}\n}`).join(",\n");
console.log(`/* ${name} ${version} (${homepage}), VS Code's differ. MIT: vscode-diff.LICENSE.
   Made by scripts/bundle-vscode-diff.mjs. */
window.vscodeDiff = (() => {
const modules = {
${body}
};
const loaded = {};
const require = (id) => {
  if (!loaded[id]) modules[id](loaded[id] = { exports: {} }, loaded[id].exports, require);
  return loaded[id].exports;
};
return new (require(${JSON.stringify(entry)}).DefaultLinesDiffComputer)();
})();`);
