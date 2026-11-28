import { test } from "@dashkite/amen"
import assert from "@dashkite/assert"
import FS from "node:fs/promises"
import Path from "node:path"
import OS from "node:os"
import generate from "../src/generate"
import resolvers from "../src/presets/browser"
import { Registry, Sky } from "../src/resolvers/index"

createQueue = ->
  pending = Promise.resolve()
  ( action ) ->
    next = pending.then action, action
    pending = next
    next

enqueue = createQueue()

assertStructure = ( map ) ->
  assert map?, "ImportMap should exist"
  assert map.imports?, "ImportMap should have 'imports' block"
  assert map.scopes?, "ImportMap should have 'scopes' block"
  assert ( Object.keys map.imports ).length > 0,
    "Imports should be populated"

assertURL = ( value ) ->
  if value.startsWith "http"
    url = new URL value
    assert !( url.pathname.includes "//" ),
      "URL pathname should not contain double slashes: #{value}"
    assert !( value.includes "//src" )
  return

assertURLs = ( map ) ->
  for key, value of map.imports
    assertURL value
  for scope, mappings of map.scopes
    for key, value of mappings
      assertURL value
  return

writeAlphaPackage = ( root ) ->
  alphaDir = Path.join root, "alpha"
  browserSrc = Path.join alphaDir, "build", "browser", "src"
  await FS.mkdir ( Path.join alphaDir, ".sky" ), recursive: true
  await FS.mkdir ( Path.join browserSrc, "helpers" ), recursive: true
  manifest = JSON.stringify
    name: "@dashkite/alpha"
    version: "1.2.3"
    exports:
      ".":
        browser: "./build/browser/src/index.js"
    imports:
      "#helpers/*": "./build/browser/src/helpers/*.js"
  await FS.writeFile ( Path.join alphaDir, "package.json" ), manifest
  hashEntries = [
    "build/browser/src/index.js: HIndex01"
    "build/browser/src/handle.js: HHandl02"
    "build/browser/src/helpers/once.js: HOnce003"
  ]
  hashes = hashEntries.join "\n"
  await FS.writeFile ( Path.join alphaDir, ".sky", "hashes.yaml" ), hashes
  indexSource =
    "import { handle } from './handle';\n" +
    "import { once } from '#helpers/once';\n" +
    "export const main = () => [handle, once];\n"
  await FS.writeFile ( Path.join browserSrc, "index.js" ), indexSource
  await FS.writeFile ( Path.join browserSrc, "handle.js" ),
    "export const handle = 'handle';\n"
  await FS.writeFile ( Path.join browserSrc, "helpers", "once.js" ),
    "export const once = 'once';\n"
  alphaDir

setupBrowserFixture = ( root ) ->
  alphaDir = await writeAlphaPackage root
  appDir = Path.join root, "app"
  appSrc = Path.join appDir, "build", "browser", "src"
  scopeDir = Path.join appDir, "node_modules", "@dashkite"
  vendorDir = Path.join appDir, "node_modules", "third-party-lib"

  await FS.mkdir appSrc, recursive: true
  await FS.mkdir scopeDir, recursive: true
  await FS.symlink alphaDir, ( Path.join scopeDir, "alpha" ), "dir"
  await FS.mkdir vendorDir, recursive: true

  vendorManifest = JSON.stringify
    name: "third-party-lib"
    version: "2.0.0"
    main: "index.js"
  await FS.writeFile ( Path.join vendorDir, "package.json" ), vendorManifest
  await FS.writeFile ( Path.join vendorDir, "index.js" ),
    "export const vendor = 'vendor';\n"

  appManifest = JSON.stringify
    name: "test-browser-app"
    version: "0.1.0"
    dependencies:
      "@dashkite/alpha": "link:../alpha"
      "third-party-lib": "2.0.0"
  await FS.writeFile ( Path.join appDir, "package.json" ), appManifest
  mainSource =
    "import { main } from '@dashkite/alpha';\n" +
    "import { vendor } from 'third-party-lib';\n" +
    "console.log(main(), vendor);\n"
  await FS.writeFile ( Path.join appSrc, "main.js" ), mainSource
  appDir

writePkg = ( dir, manifest, files ) ->
  await FS.mkdir dir, recursive: true
  await FS.writeFile ( Path.join dir, "package.json" ),
    JSON.stringify manifest
  for rel, content of files
    full = Path.join dir, rel
    await FS.mkdir ( Path.dirname full ), recursive: true
    await FS.writeFile full, content
  return

setupHybridFixture = ( root ) ->
  alphaDir = await writeAlphaPackage root
  appDir = Path.join root, "app"
  appSrc = Path.join appDir, "build", "browser", "src"
  scopeDir = Path.join appDir, "node_modules", "@dashkite"
  await FS.mkdir appSrc, recursive: true
  await FS.mkdir scopeDir, recursive: true
  await FS.symlink alphaDir, ( Path.join scopeDir, "alpha" ), "dir"

  # Sibling ../beta has .sky/hashes.yaml for 0.9.30, while app installs
  # published @dashkite/beta@0.5.0 in node_modules (must NOT use .sky!).
  await writePkg ( Path.join root, "beta" ),
    { name: "@dashkite/beta", version: "0.9.30" },
    ".sky/hashes.yaml": "build/browser/src/index.js: SiblingBetaHash\n"
    "build/browser/src/index.js": "export const beta = 'local';\n"

  await writePkg ( Path.join scopeDir, "beta" ),
    {
      name: "@dashkite/beta"
      version: "0.5.0"
      exports: { ".": { browser: "./build/browser/src/index.js" }}
    },
    "build/browser/src/index.js":
      "import { shared } from 'shared-dep';\nexport const beta = shared;\n"

  # @dashkite/beta imports shared-dep@2.0.0 first, while local ../alpha
  # imports shared-dep@1.0.0, forcing a package-root scope on ../alpha/
  await writePkg ( Path.join alphaDir, "node_modules", "shared-dep" ),
    { name: "shared-dep", version: "1.0.0", main: "index.js" },
    "index.js": "export const shared = 'v1';\n"
  await FS.writeFile ( Path.join alphaDir, "build/browser/src/handle.js" ),
    "import { shared } from 'shared-dep';\nexport const handle = shared;\n"

  await writePkg ( Path.join appDir, "node_modules", "shared-dep" ),
    { name: "shared-dep", version: "2.0.0", main: "index.js" },
    "index.js": "export const shared = 'v2';\n"

  await writePkg ( Path.join appDir, "node_modules", "pluralize" ),
    { name: "pluralize", version: "8.0.0", main: "pluralize.js" },
    "pluralize.js": "module.exports = (w) => w + 's';\n"

  await FS.writeFile ( Path.join appDir, "package.json" ),
    JSON.stringify { name: "test-hybrid-app", version: "0.1.0" }
  mainLines = [
    "import { beta } from '@dashkite/beta';"
    "import { main } from '@dashkite/alpha';"
    "import { shared } from 'shared-dep';"
    "import pluralize from 'pluralize';"
    "console.log(main(), beta, shared, pluralize);"
  ]
  await FS.writeFile ( Path.join appSrc, "main.js" ),
    "#{ mainLines.join "\n" }\n"
  appDir

assertSkyBrowserMap = ( map, originBase ) ->
  origin = "#{originBase}/@dashkite/alpha"
  indexUrl = "#{origin}/HIndex01/build/browser/src/index.js"
  handleUrl = "#{origin}/HHandl02/build/browser/src/handle.js"
  onceUrl = "#{origin}/HOnce003/build/browser/src/helpers/once.js"
  normalizedHandle = "#{origin}/HIndex01/build/browser/src/handle"

  assert.equal map.imports[ "@dashkite/alpha" ], indexUrl
  assert.equal map.imports[ "third-party-lib" ],
    "https://unpkg.com/third-party-lib@2.0.0/index.js"
  assert map.scopes[ indexUrl ]?,
    "Expected scope entry for cdn@sky module"
  assert.equal map.scopes[ indexUrl ][ normalizedHandle ], handleUrl
  assert.equal map.scopes[ indexUrl ][ "#helpers/once" ], onceUrl
  return

export default ->
  [
    test "generates an import map from an entry point using CDN resolver", ->
      map = await generate [ "build/node/src/index.js" ],
        cwd: process.cwd()
        resolvers
      assertStructure map
      assertURLs map

    test "generates an import map with entry relative to source", ->
      map = await generate [ "index.js" ],
        cwd: process.cwd()
        source: "build/node/src"
        resolvers
      assertStructure map
      assertURLs map

    test "skips cdn@sky until configured with explicit origin", ->
      await enqueue ->
        root = await FS.mkdtemp Path.join OS.tmpdir(), "atlas-gen-unconf-"
        try
          appDir = await setupBrowserFixture root
          Registry.register "cdn@sky", Sky.make()
          map = await generate [ "main.js" ],
            cwd: appDir
            source: "build/browser/src"
            platform: "browser"
            resolvers: [ "application", "cdn@sky", "local@default", "cdn@esm" ]
          assertStructure map
          assertURLs map
          assert ( map.imports[ "@dashkite/alpha" ].startsWith "file://" ),
            "Unconfigured cdn@sky should fall through to local@default"
          assert.equal map.imports[ "third-party-lib" ],
            "https://esm.sh/third-party-lib@2.0.0/index.js"
        finally
          await FS.rm root, recursive: true, force: true

    test "resolves @dashkite modules via cdn@sky with unpkg fallback", ->
      await enqueue ->
        root = await FS.mkdtemp Path.join OS.tmpdir(), "atlas-gen-"
        skyOrigin = "https://modules.example.com"
        try
          appDir = await setupBrowserFixture root
          Registry.register "cdn@sky", Sky.make origin: skyOrigin
          map = await generate [ "main.js" ],
            cwd: appDir
            source: "build/browser/src"
            platform: "browser"
            resolvers: resolvers
          assertStructure map
          assertURLs map
          assertSkyBrowserMap map, skyOrigin
        finally
          Registry.register "cdn@sky", Sky.make()
          await FS.rm root, recursive: true, force: true

    test "isolates local cdn@sky modules from node_modules on cdn@esm", ->
      await enqueue ->
        root = await FS.mkdtemp Path.join OS.tmpdir(), "atlas-gen-hybrid-"
        skyOrigin = "https://modules.example.com"
        try
          appDir = await setupHybridFixture root
          Registry.register "cdn@sky", Sky.make origin: skyOrigin
          esmMap = await generate [ "main.js" ],
            cwd: appDir
            source: "build/browser/src"
            platform: "browser"
            conditions: [ "browser" ]
            resolvers: [ "application", "cdn@sky", "cdn@esm" ]
          assertStructure esmMap
          assertURLs esmMap

          expectedAlpha =
            "#{skyOrigin}/@dashkite/alpha/HIndex01/build/browser/src/index.js"
          assert.equal esmMap.imports[ "@dashkite/alpha" ], expectedAlpha
          assert.equal esmMap.imports[ "@dashkite/beta" ],
            "https://esm.sh/@dashkite/beta@0.5.0/build/browser/src/index.js"
          assert.equal esmMap.imports[ "pluralize" ],
            "https://esm.sh/pluralize@8.0.0/pluralize.js"
          assert.equal esmMap.imports[ "shared-dep" ],
            "https://esm.sh/shared-dep@2.0.0/index.js"
          alphaRootScope = "#{skyOrigin}/@dashkite/alpha/"
          assert.equal esmMap.scopes[ alphaRootScope ]?[ "shared-dep" ],
            "https://esm.sh/shared-dep@1.0.0/index.js"
        finally
          Registry.register "cdn@sky", Sky.make()
          await FS.rm root, recursive: true, force: true

    test "rejects invalid entries at boundary", ->
      await assert.rejects -> await generate ""
      await assert.rejects -> await generate []
      await assert.rejects -> await generate [ "" ]
      await assert.rejects -> await generate null
  ]
