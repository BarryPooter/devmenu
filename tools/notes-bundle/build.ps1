<#
.SYNOPSIS
  Rebuilds the vendored notes editor in src/notes (notes-lib.js, notes-lib.css).
  Needs Node.js; run it only when updating the editor versions in package.json.
#>
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    npm install --no-audit --no-fund
    if ($LASTEXITCODE) { throw 'npm install failed' }
    $out = Join-Path $PSScriptRoot '..\..\src\notes\notes-lib.js'
    npx esbuild entry.js --bundle --minify --format=iife --legal-comments=eof --loader:.png=dataurl --loader:.svg=dataurl "--outfile=$out"
    if ($LASTEXITCODE) { throw 'esbuild failed' }
    node licenses.js
} finally { Pop-Location }
