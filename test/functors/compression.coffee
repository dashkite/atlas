import { test } from "@dashkite/amen"
import assert from "@dashkite/assert"
import Trie from "../../src/categories/trie"
import compress from "../../src/functors/compression"
import { Registry, Sky } from "../../src/resolvers/index"

setupMaeve = ( root ) ->
  root.upsertPath [
    "npm"
    "@dashkite"
    "maeve@1.0.0"
    "build"
    "node"
    "src"
  ]

setupBindings = ( root, maeve ) ->
  common = maeve.upsertPath [ "common.js" ]
  sublime = maeve.upsertPath [ "sublime", "index.js" ]
  application = root.upsertPath [ "app" ]
  application.bindings.set "@dashkite/maeve/common.js", common
  application.bindings.set "@dashkite/maeve/sublime/index.js", sublime
  return

createFixture = ->
  root = Trie.make()
  maeve = setupMaeve root
  setupBindings root, maeve
  { root, maeve }

assertPrefix = ( application, expected ) ->
  assert ( application.bindings.has "@dashkite/maeve/" ),
    "Should have created trailing-slash prefix binding"
  target = application.bindings.get "@dashkite/maeve/"
  assert.equal target, expected

assertPruned = ( application ) ->
  assert.equal ( application.bindings.has "@dashkite/maeve/common.js" ), false
  assert.equal (
    application.bindings.has "@dashkite/maeve/sublime/index.js"
  ), false

createSkyFixture = ( resolverKey = "cdn@sky" ) ->
  root = Trie.make()
  sky = root.upsertPath [
    resolverKey
    "@dashkite"
    "wayland@0.1.0"
    "build"
    "browser"
    "src"
  ]
  index = sky.upsertPath [ "index.js" ]
  handle = sky.upsertPath [ "handle.js" ]
  application = root.upsertPath [ "app" ]
  application.bindings.set "@dashkite/wayland/index.js", index
  application.bindings.set "@dashkite/wayland/handle.js", handle
  { root, index, handle }

export default ->
  [
    test "collapses exact file mappings into directory prefix mappings", ->
      { root, maeve } = createFixture()
      root = compress root
      application = root.children.get "app"
      assertPrefix application, maeve
      assertPruned application

    test "skips compressing targets belonging to cdn@sky", ->
      { root, index, handle } = createSkyFixture()
      compress root
      application = root.children.get "app"
      assert.equal ( application.bindings.has "@dashkite/wayland/" ), false
      assert.equal ( application.bindings.get "@dashkite/wayland/index.js" ),
        index
      assert.equal ( application.bindings.get "@dashkite/wayland/handle.js" ),
        handle

    test "skips compressing targets of non-compressible custom resolvers", ->
      Registry.register "cdn@custom-sky",
        Sky.make origin: "https://modules.example.com"
      { root, index, handle } = createSkyFixture "cdn@custom-sky"
      compress root, [ "cdn@custom-sky" ]
      application = root.children.get "app"
      assert.equal ( application.bindings.has "@dashkite/wayland/" ), false
      assert.equal ( application.bindings.get "@dashkite/wayland/index.js" ),
        index
      assert.equal ( application.bindings.get "@dashkite/wayland/handle.js" ),
        handle
  ]
