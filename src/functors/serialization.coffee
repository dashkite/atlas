import Resolvers from "../resolvers"
import { URL } from "node:url"

isHTTP = ( url ) ->
  ( url.startsWith "http://" ) || ( url.startsWith "https://" )

isRelative = ( label ) ->
  ( label.startsWith "./" ) || ( label.startsWith "../" )

normalizeBindingKey = ( label, scopeKey ) ->
  if ( isHTTP scopeKey ) && ( isRelative label )
    ( new URL label, scopeKey ).href
  else
    label

serializeBindings = ( bindings, scopeKey ) ->
  entries = for [ label, target ] from bindings
    [( normalizeBindingKey label, scopeKey ), target ]
  Object.fromEntries entries

collectScopes = ( parent, resolver, scopes ) ->
  for child from parent.children.values()
    if child.bindings.size > 0
      key = resolver.resolve child.getAddress()
      scopes[ key ] = serializeBindings child.bindings, key
    collectScopes child, resolver, scopes
  scopes

functor = ( trie, keys ) ->
  resolver = Resolvers.Registry.make keys
  imports: Object.fromEntries trie.bindings
  scopes: collectScopes trie, resolver, {}

export default functor