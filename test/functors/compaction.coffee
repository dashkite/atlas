import { test } from "@dashkite/amen"
import assert from "@dashkite/assert"
import Trie from "../../src/categories/trie"
import compact from "../../src/functors/compaction"

setupSource = ( root, target ) ->
  node = root.upsertPath [ "app", "src", "index.js" ]
  node.bindings.set "a", target
  node = root.upsertPath [ "app", "src", "helper.js" ]
  node.bindings.set "a", target

setupLibrary = ( root, target ) ->
  node = root.upsertPath [ "app", "lib", "index.js" ]
  node.bindings.set "a", target

setupTrie = ( source, library ) ->
  root = Trie.make()
  setupSource root, source
  setupLibrary root, library
  root

verifyApplication = ( root ) ->
  application = root.children.get "app"
  source = application.children.get "src"
  assert.equal ( application.bindings.has "a" ), false
  assert.equal ( source.bindings.has "a" ), false

verifyLibrary = ( root, target ) ->
  application = root.children.get "app"
  library = application.children.get "lib"
  index = library.children.get "index.js"
  assert.equal ( library.bindings.get "a" ), target
  assert.equal ( index.bindings.has "a" ), false

verifyCompacted = ( root, source, library ) ->
  assert.equal ( root.bindings.get "a" ), source
  verifyApplication root
  verifyLibrary root, library

testCompaction = ->
  source = Trie.make "targetA"
  library = Trie.make "targetB"
  verifyCompacted ( compact setupTrie source, library ), source, library

testScopedPreservation = ->
  root = Trie.make()
  handleTarget = Trie.make "handle.js"
  sharedTarget = Trie.make "shared.js"
  onceTarget = Trie.make "once.js"
  joyTarget = Trie.make "joy.js"

  src = root.upsertPath [
    "cdn@sky/@dashkite/wayland@0.1.0"
    "build"
    "browser"
    "src"
  ]
  index = src.upsertPath [ "index.js" ]
  index.bindings.set "./handle", handleTarget
  index.bindings.set "../shared", sharedTarget
  index.bindings.set "#helpers/once", onceTarget
  index.bindings.set "@dashkite/joy", joyTarget

  other = src.upsertPath [ "other.js" ]
  other.bindings.set "@dashkite/joy", joyTarget

  compact root

  assert.equal ( root.bindings.get "@dashkite/joy" ), joyTarget
  assert.equal ( src.bindings.size ), 0
  assert.equal ( index.bindings.get "./handle" ), handleTarget
  assert.equal ( index.bindings.get "../shared" ), sharedTarget
  assert.equal ( index.bindings.get "#helpers/once" ), onceTarget
  assert.equal ( index.bindings.has "@dashkite/joy" ), false

export default ->
  [
    test "safely lifts scopes without label collisions", testCompaction
    test "never lifts relative or # specifiers out of enclosing scope",
      testScopedPreservation
  ]