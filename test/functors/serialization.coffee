import { test } from "@dashkite/amen"
import assert from "@dashkite/assert"
import Trie from "../../src/categories/trie"
import serialize from "../../src/functors/serialization"
import { Registry, Sky } from "../../src/resolvers/index"

Targets =
  parent: "https://cdn.example.com/@dashkite/maeve@1.0.0/lib/index.js"
  child: "https://cdn.example.com/nested@0.1.0/index.js"
  sibling: "https://cdn.example.com/foo@2.0.0/index.js"

Expectations =
  base:
    imports:
      helper: "/src/helper.js"
    scopes:
      "https://cdn.example.com/@dashkite/maeve@1.0.0/":
        "https://cdn.example.com/@dashkite/maeve@1.0.0/": Targets.parent

  nested:
    imports:
      helper: "/src/helper.js"
    scopes:
      "https://cdn.example.com/@dashkite/maeve@1.0.0/":
        "https://cdn.example.com/@dashkite/maeve@1.0.0/": Targets.parent
      "https://cdn.example.com/@dashkite/maeve@1.0.0/node/nested@0.1.0/":
        "https://cdn.example.com/@dashkite/maeve@1.0.0/node/nested@0.1.0/":
          Targets.child
      "https://cdn.example.com/foo@2.0.0/":
        "https://cdn.example.com/foo@2.0.0/": Targets.sibling

bindScope = ( node, path, target ) ->
  scope = node.upsertPath path
  scope.bindings.set "./", target
  scope

Fixtures =
  base: ->
    root = Trie.make()
    root.bindings.set "helper", "/src/helper.js"
    bindScope root, [ "node", "@dashkite", "maeve@1.0.0" ], Targets.parent
    root

  nested: ->
    root = Fixtures.base()
    parent = root.upsertPath [ "node", "@dashkite", "maeve@1.0.0" ]
    bindScope parent, [ "node", "nested@0.1.0" ], Targets.child
    bindScope root, [ "node", "foo@2.0.0" ], Targets.sibling
    root

resolver =
  decode: ( _url ) ->
    module:
      scope: "@dashkite"
      name: "maeve"
      version: "1.0.0"
  resolve: ( url ) ->
    "https://cdn.example.com/#{ url.replace "atlas://node/", "" }/"

export default ->
  [
    test "serializes Trie to WHATWG importmap JSON format", ->
      Registry.register "node", resolver
      map = serialize Fixtures.base(), [ "node" ]
      assert.deepEqual map, Expectations.base

    test "serializes nested and sibling scopes correctly", ->
      Registry.register "node", resolver
      map = serialize Fixtures.nested(), [ "node" ]
      assert.deepEqual map, Expectations.nested

    test "preserves immutability of input Trie", ->
      root = Fixtures.nested()
      Registry.register "node", resolver
      bindings = new Map root.bindings
      children = new Map root.children
      serialize root, [ "node" ]
      assert.deepEqual ( Array.from root.bindings ), Array.from bindings
      assert.deepEqual ( Array.from root.children ), Array.from children

    test "normalizes relative keys under HTTP scopes cleanly", ->
      skyOrigin = "https://modules.example.com"
      pkgBase = "#{skyOrigin}/@dashkite/wayland"
      scopeHref = "#{pkgBase}/abc12345/build/browser/src/sub/index.js"
      handleHref = "#{pkgBase}/def67890/build/browser/src/sub/handle.js"
      sharedHref = "#{pkgBase}/ghi11111/build/browser/src/shared.js"
      onceHref = "#{pkgBase}/jkl22222/build/browser/src/helpers/once.js"
      joyHref = "https://unpkg.com/@dashkite/joy@0.12.40/index.js"
      normHandle = "#{pkgBase}/abc12345/build/browser/src/sub/handle"
      normShared = "#{pkgBase}/abc12345/build/browser/src/shared"

      Registry.register "sky-test",
        resolve: ( url ) ->
          if url.includes "app"
            "file:///workspace/app/src/index.js"
          else
            scopeHref

      root = Trie.make()
      httpScope = root.upsertPath [ "sky-test", "mod" ]
      httpScope
        .bindings
        .set "./handle", handleHref
      httpScope
        .bindings
        .set "../shared", sharedHref
      httpScope
        .bindings
        .set "#helpers/once", onceHref
      httpScope
        .bindings
        .set "@dashkite/joy", joyHref

      fileScope = root.upsertPath [ "sky-test", "app" ]
      fileScope
        .bindings
        .set "./local", "file:///workspace/app/src/local.js"

      map = serialize root, [ "sky-test" ]
      expectedHttp = {}
      expectedHttp[ normHandle ] = handleHref
      expectedHttp[ normShared ] = sharedHref
      expectedHttp[ "#helpers/once" ] = onceHref
      expectedHttp[ "@dashkite/joy" ] = joyHref

      assert.deepEqual map.scopes[ scopeHref ], expectedHttp
      assert.deepEqual map.scopes[ "file:///workspace/app/src/index.js" ],
        "./local": "file:///workspace/app/src/local.js"

    test "serializes cdn@sky package-root scopes with trailing slash", ->
      skyOrigin = "https://modules.example.com"
      Registry.register "sky-scope-test", Sky.make origin: skyOrigin
      root = Trie.make()
      pkg = root.upsertPath [ "sky-scope-test/@dashkite/codex@0.9.30" ]
      pkg.upsertPath [ "build", "browser", "src", "index.js" ]
      pkg
        .bindings
        .set "@dashkite/joy",
          "https://esm.sh/@dashkite/joy@0.7.5/build/browser/src/index.js"

      map = serialize root, [ "sky-scope-test" ]
      assert.deepEqual map.scopes[ "#{skyOrigin}/@dashkite/codex/" ],
        "@dashkite/joy":
          "https://esm.sh/@dashkite/joy@0.7.5/build/browser/src/index.js"
  ]
