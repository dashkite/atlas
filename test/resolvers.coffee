import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { isString, isArray } from "@dashkite/joy/type"
import FS from "node:fs/promises"
import Path from "node:path"
import OS from "node:os"
import {
  Registry
  Application
  Node
  CDN
  Local
  Sky
} from "../src/resolvers/index"
import presets from "../src/presets/index"

template = "https://unpkg.com/{scope?}/{versioned}/{path*}"

Factories =
  cdn: ->
    CDN.make { template }

  local: ->
    Local.make root: "/root", patterns: [ "**/.tempo/repos/**/*" ]

  meta: ->
    Stub.register "test1"
    Stub.register "test2"
    Registry.make [ "test1" ]

Assertions =
  module: ( descriptor, expected ) ->
    assert.equal descriptor.resolver, expected.resolver
    assert.equal descriptor.module.scope, expected.scope
    assert.equal descriptor.module.name, expected.name
    assert.equal descriptor.module.version, expected.version
    assert.equal descriptor.path, expected.path

Stub =
  register: ( name ) ->
    Registry.register name,
      encode: -> "atlas://#{name}"
      decode: -> {}
      resolve: -> "http://#{name}"

withSkyFixture = ( action ) ->
  root = await FS.mkdtemp Path.join OS.tmpdir(), "atlas-sky-"
  try
    appDir = Path.join root, "app"
    alphaDir = Path.join root, "alpha"
    publishedAlpha = Path.join appDir, "node_modules", "@dashkite", "alpha"

    await FS.mkdir appDir, recursive: true
    await FS.mkdir ( Path.join alphaDir, ".sky" ), recursive: true
    await FS.mkdir ( Path.join alphaDir, "build", "browser", "src" ),
      recursive: true
    await FS.mkdir ( Path.join alphaDir, "build", "node", "src" ),
      recursive: true
    await FS.writeFile ( Path.join alphaDir, ".sky", "hashes.yaml" ),
      "build/browser/src/index.js: AbCd1234\n"

    await FS.mkdir ( Path.join publishedAlpha, ".sky" ), recursive: true
    await FS.mkdir ( Path.join publishedAlpha, "build", "browser", "src" ),
      recursive: true
    await FS.writeFile ( Path.join publishedAlpha, ".sky", "hashes.yaml" ),
      "build/browser/src/index.js: NpmHash99\n"

    await action { root, appDir, alphaDir, publishedAlpha }
  finally
    await FS.rm root, recursive: true, force: true

export default -> [
  test "Registry & Meta Resolver", [
    test "registers and retrieves resolvers", ->
      Registry.register "test@param", { foo: "bar" }
      resolver = Registry.get "test@param"
      assert.equal resolver.foo, "bar"

    test "Meta Resolver aggregates match", ->
      Registry.register "test1", match: -> false
      Registry.register "test2", match: -> true
      Registry.register "test3", match: -> false
      resolver = Registry.make [ "test1", "test2", "test3" ]
      assert.equal ( resolver.match { source: "foo", cwd: "/root" }), "test2"

    test "Meta Resolver validates keys on encode", ->
      resolver = Factories.meta()
      resolver.encode { resolver: "test1", module: { name: "foo" }, path: "/" }
      invalid = { resolver: "test2", module: { name: "foo" }, path: "/" }
      assert.throws ( -> resolver.encode invalid ),
        "Resolver test2 not in configured keys"

    test "Meta Resolver validates keys on decode", ->
      resolver = Factories.meta()
      resolver.decode "atlas://test1/foo"
      assert.throws ( -> resolver.decode "atlas://test2/foo" ),
        "Resolver test2 not in configured keys"

    test "Meta Resolver validates keys on resolve", ->
      resolver = Factories.meta()
      resolver.resolve "atlas://test1/foo"
      assert.throws ( -> resolver.resolve "atlas://test2/foo" ),
        "Resolver test2 not in configured keys"
  ]

  test "Application Resolver", [
    test "matches intra-package paths unconditionally", ->
      resolver = Application.make()
      assert resolver.match { source: "src/index.coffee", cwd: "/root" }

    test "rejects paths containing node_modules", ->
      resolver = Application.make()
      source = "node_modules/foo/index.js"
      assert !resolver.match { source, cwd: "/root" }

    test "rejects paths escaping cwd (..)", ->
      resolver = Application.make()
      assert !resolver.match { source: "../src/index.coffee", cwd: "/root" }

    test "encodes target to virtual root", ->
      resolver = Application.make()
      url = resolver.encode
        resolver: "application"
        module: { name: "app" }
        path: "/src/index.coffee"
      assert.equal "atlas://application/src/index.coffee", url

    test "decodes atlas URL", ->
      resolver = Application.make()
      descriptor = resolver.decode "atlas://application/src/index.coffee"
      assert.equal descriptor.resolver, "application"
      assert.equal descriptor.path, "/src/index.coffee"

    test "resolves to physical path", ->
      resolver = Application.make()
      url = resolver.resolve "atlas://application/src/index.coffee"
      assert isString url
  ]

  test "Node Resolver", [
    test "matches paths containing node_modules", ->
      resolver = Node.make()
      source = "node_modules/foo/index.js"
      assert resolver.match { source, cwd: "/root" }

    test "rejects paths lacking node_modules", ->
      resolver = Node.make()
      assert !resolver.match { source: "src/index.coffee", cwd: "/root" }

    test "encodes dependency object", ->
      resolver = Node.make()
      url = resolver.encode
        resolver: "node"
        module: { scope: "@dashkite", name: "foo", version: "1.0.0" }
        path: "/build/index.js"
      assert.equal "atlas://node/@dashkite/foo@1.0.0/build/index.js", url

    test "decodes atlas URL", ->
      resolver = Node.make()
      url = "atlas://node/@dashkite/foo@1.0.0/build/index.js"
      Assertions.module ( resolver.decode url ),
        resolver: "node", scope: "@dashkite"
        name: "foo", version: "1.0.0", path: "/build/index.js"

    test "decodes unscoped atlas URL", ->
      resolver = Node.make()
      url = "atlas://node/foo@1.0.0/build/index.js"
      Assertions.module ( resolver.decode url ),
        resolver: "node", scope: undefined
        name: "foo", version: "1.0.0", path: "/build/index.js"

    test "resolves to physical path", ->
      resolver = Node.make()
      url = resolver.resolve "atlas://node/@dashkite/foo@1.0.0/build/index.js"
      assert isString url

    test "resolves scoped package-root URL to physical path", ->
      resolver = Node.make()
      url = resolver.resolve "atlas://node/@dashkite/foo@1.0.0"
      assert isString url
      assert url.endsWith "node_modules/@dashkite/foo"

    test "resolves unscoped package-root URL to physical path", ->
      resolver = Node.make()
      url = resolver.resolve "atlas://node/foo@1.0.0"
      assert isString url
      assert url.endsWith "node_modules/foo"
  ]

  test "CDN Resolver", [
    test "matches paths containing node_modules", ->
      resolver = Factories.cdn()
      source = "node_modules/foo/index.js"
      assert resolver.match { source, cwd: "/root" }

    test "encodes dependency object", ->
      resolver = Factories.cdn()
      url = resolver.encode
        resolver: "cdn@unpkg"
        module: { scope: "@dashkite", name: "foo", version: "1.0.0" }
        path: "/build/index.js"
      assert.equal "atlas://cdn@unpkg/@dashkite/foo@1.0.0/build/index.js", url

    test "decodes atlas URL", ->
      resolver = Factories.cdn()
      url = "atlas://cdn@unpkg/@dashkite/foo@1.0.0/build/index.js"
      descriptor = resolver.decode url
      assert.equal descriptor.resolver, "cdn@unpkg"
      assert.equal descriptor.module.scope, "@dashkite"

    test "decodes unscoped atlas URL", ->
      resolver = Factories.cdn()
      url = "atlas://cdn@unpkg/foo@1.0.0/build/index.js"
      Assertions.module ( resolver.decode url ),
        resolver: "cdn@unpkg", scope: undefined
        name: "foo", version: "1.0.0", path: "/build/index.js"

    test "resolves using URL Codex template", ->
      resolver = Factories.cdn()
      target = "atlas://cdn@unpkg/@dashkite/foo@1.0.0/build/index.js"
      url = resolver.resolve target
      assert.equal "https://unpkg.com/@dashkite/foo@1.0.0/build/index.js", url

    test "resolves unscoped using URL Codex template", ->
      resolver = Factories.cdn()
      url = resolver.resolve "atlas://cdn@unpkg/foo@1.0.0/build/index.js"
      assert.equal "https://unpkg.com/foo@1.0.0/build/index.js", url

    test "resolves scoped package-root URL using template", ->
      resolver = Factories.cdn()
      url = resolver.resolve "atlas://cdn@unpkg/@dashkite/foo@1.0.0"
      assert.equal "https://unpkg.com/@dashkite/foo@1.0.0", url

    test "resolves unscoped package-root URL using template", ->
      resolver = Factories.cdn()
      url = resolver.resolve "atlas://cdn@unpkg/foo@1.0.0"
      assert.equal "https://unpkg.com/foo@1.0.0", url
  ]

  test "Local Resolver", [
    test "matches configured deep glob patterns", ->
      resolver = Factories.local()
      context =
        source: "/root/.tempo/repos/foo/build/node/src/index.js"
        cwd: "/root/app"
      assert resolver.match context
      assert !resolver.match { source: "/other/foo/index.js", cwd: "/root/app" }

    test "encodes dependency object", ->
      resolver = Factories.local()
      url = resolver.encode
        resolver: "local@central-park"
        module: { scope: "@scope", name: "foo", version: "1.0.0" }
        path: "/build/node/src/index.js"
      expected =
        "atlas://local@central-park/@scope/foo@1.0.0/build/node/src/index.js"
      assert.equal expected, url

    test "decodes scoped atlas URL", ->
      resolver = Factories.local()
      url =
        "atlas://local@central-park/@scope/foo@1.0.0/build/node/src/index.js"
      Assertions.module ( resolver.decode url ),
        resolver: "local@central-park", scope: "@scope"
        name: "foo", version: "1.0.0", path: "/build/node/src/index.js"

    test "decodes unscoped atlas URL", ->
      resolver = Factories.local()
      url = "atlas://local@central-park/foo@1.0.0/build/node/src/index.js"
      Assertions.module ( resolver.decode url ),
        resolver: "local@central-park", scope: undefined
        name: "foo", version: "1.0.0", path: "/build/node/src/index.js"

    test "resolves to physical path", ->
      resolver = Factories.local()
      target =
        "atlas://local@central-park/@scope/foo@1.0.0/build/node/src/index.js"
      url = resolver.resolve target
      assert isString url

    test "resolves scoped package-root URL to physical path", ->
      resolver = Factories.local()
      url = resolver.resolve "atlas://local@central-park/@scope/foo@1.0.0"
      assert.equal "file:///root", url

    test "resolves unscoped package-root URL to physical path", ->
      resolver = Factories.local()
      url = resolver.resolve "atlas://local@central-park/foo@1.0.0"
      assert.equal "file:///root", url
  ]

  test "Sky Resolver", [
    test "defaults origin to null, scope, strict, and compressible: false", ->
      resolver = Sky.make()
      assert.equal resolver.origin, null
      assert.equal resolver.scope, "@dashkite"
      assert.equal resolver.strict, false
      assert.equal resolver.compressible, false

    test "remains inactive on match and throws on resolve when unconfigured",
      ->
        await withSkyFixture ({ appDir }) ->
          resolver = Sky.make root: appDir
          matched = resolver.match
            source: "../alpha/build/browser/src/index.js"
            module:
              name: "@dashkite/alpha"
              version: "1.0.0"
              path: "../alpha"
            cwd: appDir
          assert.equal matched, false

          url =
            "atlas://cdn@sky/@dashkite/alpha@1.0.0/build/browser/src/index.js"
          assert.throws ( -> resolver.resolve url ),
            "Sky resolver requires a configured origin"

    test "rejects strict mode or invalid origins at configuration", ->
      assert.throws ( -> Sky.make strict: true ),
        "Sky resolver requires an origin when strict is true"
      assert.throws ( -> Sky.make origin: "" ),
        "Invalid Sky resolver configuration"
      assert.throws ( -> Sky.make origin: null ),
        "Invalid Sky resolver configuration"
      resolver = Sky.make origin: "https://cdn.example.com/"
      assert.equal resolver.origin, "https://cdn.example.com"
      assert.throws ( -> Sky.make origin: "ftp://cdn.example.com" ),
        "Sky resolver origin must use http or https: ftp://cdn.example.com"
      assert.throws ( -> Sky.make origin: "not-a-url" ),
        "Invalid Sky resolver origin: not-a-url"

    test "activates unconfigured resolver via configure({ origin })", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make root: appDir
        resolver.configure origin: "https://modules.example.com/"
        assert.equal resolver.origin, "https://modules.example.com"
        matched = resolver.match
          source: "../alpha/build/browser/src/index.js"
          module:
            name: "@dashkite/alpha"
            version: "1.0.0"
            path: "../alpha"
          cwd: appDir
        assert.equal matched, true
        url =
          "atlas://cdn@sky/@dashkite/alpha@1.0.0/build/browser/src/index.js"
        assert.equal ( resolver.resolve url ),
          "https://modules.example.com/@dashkite/alpha/" +
          "AbCd1234/build/browser/src/index.js"

    test "matches local @dashkite browser file from module.path hashes", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make
          root: appDir
          origin: "https://modules.example.com"
        matched = resolver.match
          source: "../alpha/build/browser/src/index.js"
          module:
            name: "@dashkite/alpha"
            version: "1.0.0"
            path: "../alpha"
          cwd: appDir
        assert.equal matched, true

    test "never matches published packages inside node_modules", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make
          root: appDir
          origin: "https://modules.example.com"
          strict: true
        matchedDirect = resolver.match
          source: "node_modules/@dashkite/alpha/build/browser/src/index.js"
          module:
            name: "@dashkite/alpha"
            version: "0.5.0"
            path: "node_modules/@dashkite/alpha"
          cwd: appDir
        assert.equal matchedDirect, false

        matchedNested = resolver.match
          source: "../scout/node_modules/.pnpm/@dashkite+alpha@0.5.0/" +
            "node_modules/@dashkite/alpha/build/browser/src/index.js"
          module:
            name: "@dashkite/alpha"
            version: "0.5.0"
            path: "../scout/node_modules/.pnpm/@dashkite+alpha@0.5.0/" +
              "node_modules/@dashkite/alpha"
          cwd: appDir
        assert.equal matchedNested, false

    test "returns false when node build path is absent from hashes", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make
          root: appDir
          origin: "https://modules.example.com"
          strict: true
        matched = resolver.match
          source: "../alpha/build/node/src/index.js"
          module:
            name: "@dashkite/alpha"
            version: "1.0.0"
            path: "../alpha"
          cwd: appDir
        assert.equal matched, false

    test "returns false for non-matching scope", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make
          root: appDir
          origin: "https://modules.example.com"
        matched = resolver.match
          source: "../lodash/index.js"
          module:
            name: "lodash"
            version: "4.17.21"
            path: "../lodash"
          cwd: appDir
        assert.equal matched, false

    test "throws in strict mode when local build/browser file lacks hash", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make
          root: appDir
          origin: "https://modules.example.com"
          strict: true
        assert.throws ( ->
          resolver.match
            source: "../alpha/build/browser/src/other.js"
            module:
              name: "@dashkite/alpha"
              version: "1.0.0"
              path: "../alpha"
            cwd: appDir
        ), "No hash for [ build/browser/src/other.js ] in [ @dashkite/alpha ]"

        assert.throws ( ->
          resolver.match
            source: "../missing/build/browser/src/index.js"
            module:
              name: "@dashkite/missing"
              version: "1.0.0"
              path: "../missing"
            cwd: appDir
        ), "Missing .sky/hashes.yaml for [ @dashkite/missing ]"

    test "encodes, decodes, and resolves atlas://cdn@sky URLs", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make
          root: appDir
          origin: "https://modules.example.com/"
        url = resolver.encode
          resolver: "cdn@sky"
          module: { name: "@dashkite/alpha", version: "1.0.0" }
          path: "/build/browser/src/index.js"
        assert.equal url,
          "atlas://cdn@sky/@dashkite/alpha@1.0.0/build/browser/src/index.js"

        descriptor = resolver.decode url
        assert.equal descriptor.resolver, "cdn@sky"
        assert.equal descriptor.module.scope, "@dashkite"
        assert.equal descriptor.module.name, "alpha"

        resolved = resolver.resolve url
        expectedUrl = "https://modules.example.com/@dashkite/alpha/" +
          "AbCd1234/build/browser/src/index.js"
        assert.equal resolved, expectedUrl

    test "throws on resolve when hash entry is missing", ->
      await withSkyFixture ({ appDir }) ->
        resolver = Sky.make
          root: appDir
          origin: "https://modules.example.com"
        url =
          "atlas://cdn@sky/@dashkite/alpha@1.0.0/build/browser/src/missing.js"
        assert.throws ( -> resolver.resolve url ),
          "No hash for [ build/browser/src/missing.js ] in [ @dashkite/alpha ]"

    test "does not leak stale hashes across cwd switches", ->
      root = await FS.mkdtemp Path.join OS.tmpdir(), "atlas-sky-cwd-"
      try
        writeWorkspace = ( name, hash ) ->
          wsDir = Path.join root, name
          appDir = Path.join wsDir, "app"
          pkgDir = Path.join wsDir, "pkg"
          await FS.mkdir appDir, recursive: true
          await FS.mkdir ( Path.join pkgDir, "build", "browser", "src" ),
            recursive: true
          if hash?
            await FS.mkdir ( Path.join pkgDir, ".sky" ), recursive: true
            await FS.writeFile ( Path.join pkgDir, ".sky", "hashes.yaml" ),
              "build/browser/src/index.js: #{hash}\n"
          appDir

        projA = await writeWorkspace "wsA", "HashA111"
        projB = await writeWorkspace "wsB", null
        projC = await writeWorkspace "wsC", "HashC333"

        resolver = Sky.make
          root: projA
          origin: "https://modules.example.com"
        pkgModule =
          name: "@dashkite/pkg"
          version: "1.0.0"
          path: "../pkg"
        source = "../pkg/build/browser/src/index.js"
        skyUrl =
          "atlas://cdn@sky/@dashkite/pkg@1.0.0/build/browser/src/index.js"

        assert.equal (
          resolver.match { source, module: pkgModule, cwd: projA }
        ), true
        assert.equal ( resolver.resolve skyUrl ),
          "https://modules.example.com/@dashkite/pkg/HashA111/" +
          "build/browser/src/index.js"

        assert.equal (
          resolver.match { source, module: pkgModule, cwd: projB }
        ), false
        assert.throws ( -> resolver.resolve skyUrl ),
          "No hash for [ build/browser/src/index.js ] in [ @dashkite/pkg ]"

        assert.equal (
          resolver.match { source, module: pkgModule, cwd: projC }
        ), true
        assert.equal ( resolver.resolve skyUrl ),
          "https://modules.example.com/@dashkite/pkg/HashC333/" +
          "build/browser/src/index.js"
      finally
        await FS.rm root, recursive: true, force: true

    test "resolves package-root URLs to trailing-slash CDN prefixes", ->
      resolver = Sky.make origin: "https://modules.example.com/"
      assert.equal (
        resolver.resolve "atlas://cdn@sky/@dashkite/url-codex@0.9.30"
      ), "https://modules.example.com/@dashkite/url-codex/"
      assert.equal (
        resolver.resolve "atlas://cdn@sky/@dashkite/url-codex@0.9.30/"
      ), "https://modules.example.com/@dashkite/url-codex/"
      assert.equal (
        resolver.resolve "atlas://cdn@sky/@dashkite/url-codex"
      ), "https://modules.example.com/@dashkite/url-codex/"

      unconfigured = Sky.make()
      assert.throws ( ->
        unconfigured.resolve "atlas://cdn@sky/@dashkite/url-codex@0.9.30"
      ), "Sky resolver requires a configured origin"

      assert.throws ( ->
        resolver.resolve "atlas://cdn@sky/unscoped@1.0.0"
      ), "Sky resolver requires scoped module in URL: " +
        "atlas://cdn@sky/unscoped@1.0.0"
  ]

  test "Resolver Presets", [
    test "Node preset exports keys", ->
      keys = presets.node
      assert isArray keys
      assert keys.includes "application"
      assert keys.includes "node"

    test "Browser preset prioritizes cdn@sky", ->
      keys = presets.browser
      assert.deepEqual keys,
        [ "application", "cdn@sky", "local@default", "cdn@unpkg" ]
  ]
]
