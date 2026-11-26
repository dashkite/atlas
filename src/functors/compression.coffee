import Resolvers from "../resolvers"

isNotEmpty = ( segment ) -> segment.length > 0

parseResolverKey = ( address ) ->
  { username, hostname } = new URL address
  if username
    "#{decodeURIComponent username}@#{decodeURIComponent hostname}"
  else
    decodeURIComponent hostname

isCompressible = ( target, registry ) ->
  address = target.getAddress()
  if address == "atlas://"
    true
  else
    key = parseResolverKey address
    if key == "cdn@sky"
      false
    else if key.length == 0
      true
    else
      resolver =
        if registry?
          try registry.get key catch then null
        else
          Resolvers.Registry.get key
      resolver?.compressible != false

extractSuffix = ( label, prefix ) ->
  suffix = label.substring prefix.length
  ( suffix.split "/" ).filter isNotEmpty

stepAncestor = ( current, segment ) ->
  if ( current? ) && ( current.segment == segment )
    current.parent
  else
    null

findAncestor = ( node, segments ) ->
  [ segments... ]
    .reverse()
    .reduce stepAncestor, node

matchBinding = ({ label, target, prefix, registry }) ->
  if ( label.startsWith prefix ) && ( isCompressible target, registry )
    ancestor = findAncestor target, ( extractSuffix label, prefix )
    if ancestor?
      { label, ancestor }
    else
      null
  else
    null

findMatches = ( bindings, prefix, registry ) ->
  matches = []
  for [ label, target ] from bindings
    match = matchBinding { label, target, prefix, registry }
    if match?
      matches.push match
  matches

resolveGroup = ( matches ) ->
  candidate = matches[ 0 ].ancestor
  if matches.every ( match ) -> match.ancestor == candidate
    group: matches.map ( match ) -> match.label
    candidate: candidate
  else
    null

evaluatePrefix = ( node, prefix, registry ) ->
  matches = findMatches node.bindings, prefix, registry
  if matches.length > 1
    resolveGroup matches
  else
    null

generatePrefixes = ( label ) ->
  parts = label.split "/"
  limit = if label.endsWith "/" then parts.length - 2 else parts.length - 1
  prefixes = []
  if limit >= 1
    for i in [ 1..limit ] by 1
      prefixes.push (( parts.slice 0, i ).join "/" ) + "/"
  prefixes

collectPrefixes = ( bindings ) ->
  prefixes = new Set()
  for [ label ] from bindings
    for prefix in generatePrefixes label
      prefixes.add prefix
  ( Array.from prefixes ).sort ( first, second ) ->
    second.length - first.length

replaceBindings = ( node, prefix, result ) ->
  for label in result.group
    node.bindings.delete label
  node.bindings.set prefix, result.candidate
  return

compressPrefix = ( node, prefix, registry ) ->
  result = evaluatePrefix node, prefix, registry
  if result?
    replaceBindings node, prefix, result
  return

compressNode = ( node, registry ) ->
  for prefix in collectPrefixes node.bindings
    compressPrefix node, prefix, registry
  return

compress = ( node, registry ) ->
  for child from node.children.values()
    compress child, registry
  compressNode node, registry
  return

functor = ( trie, keys = null ) ->
  registry = if keys? then Resolvers.Registry.make keys else null
  compress trie, registry
  trie

export default functor