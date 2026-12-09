// Writes src/notes/LICENSES.txt from the installed packages (run by build.ps1).
const fs = require('fs'), path = require('path');
const pkgs = ['@toast-ui/editor', '@toast-ui/editor-plugin-code-syntax-highlight', 'prismjs'];
const mit = fs.readFileSync('node_modules/prismjs/LICENSE', 'utf8').replace(/Copyright \(c\) .*\n/, '');
let out = 'Third-party code in notes-lib.js and notes-lib.css (built by tools/notes-bundle).\n'
  + 'License comments of nested dependencies (DOMPurify, tslib, ...) are kept at the end of notes-lib.js.\n\n';
for (const p of pkgs) {
  const dir = path.join('node_modules', p), meta = require(path.resolve(dir, 'package.json'));
  const lic = fs.readdirSync(dir).find(f => /^licen[cs]e/i.test(f));
  out += `== ${p} ${meta.version} (${meta.license}) ==\n`;
  out += lic ? fs.readFileSync(path.join(dir, lic), 'utf8') : `Copyright (c) ${meta.author?.name || meta.author || 'NHN Cloud Corp.'}\n${mit}`;
  out += '\n\n';
}
fs.writeFileSync('../../src/notes/LICENSES.txt', out);
