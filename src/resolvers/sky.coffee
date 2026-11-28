import AJV from "ajv"
import FS from "node:fs"
import Path from "node:path"
import { URL } from "node:url"
import yaml from "js-yaml"
import { isObject, isString } from "@dashkite/joy/type"
import AtlasURL from "../url"

defaultScope = "@dashkite"

ajv = new AJV()

validateConfiguration = ajv.compile
  type: "object"
  properties:
    origin:
      type: "string"
      minLength: 1
    scope:
      type: "string"
      minLength: 1
    root:
      type: "string"
      minLength: 1
    strict:
      type: "boolean"

validateOrigin = ( origin ) ->
  try
    parsed = new URL origin
  catch
    throw new Error "Invalid Sky resolver origin: #{ origin }"
  if !( parsed.protocol in [ "http:", "https:" ])
    throw new Error "Sky resolver origin must use http or https: #{ origin }"
  origin.replace /\/+$/, ""

normalizeConfiguration = ( configuration = {}) ->
  if validateConfiguration configuration
    origin = if configuration.origin?
      validateOrigin configuration.origin
    else
      null
    scope = configuration.scope ? defaultScope
    if !( scope.startsWith "@" )
      throw new Error "Sky resolver scope must start with '@': #{ scope }"
    root = Path.resolve ( configuration.root ? process.cwd() )
    strict = configuration.strict ? false
    if strict && ( !origin? )
      throw new Error "Sky resolver requires an origin when strict is true"
    { origin, scope, root, strict }
  else
    throw new Error "Invalid Sky resolver configuration"

getPackageName = ( module ) ->
  if !module?
    null
  else if isString module.scope
    "#{module.scope}/#{module.name}"
  else if isString module.name
    module.name
  else
    null

getShortName = ( pkgName, scope ) ->
  prefix = "#{scope}/"
  if pkgName?.startsWith prefix
    pkgName.slice prefix.length
  else
    null

normalizeSlashes = ( value ) ->
  if Path.sep == "/"
    value
  else
    ( value.split Path.sep ).join "/"

stripLeadingSlash = ( value ) ->
  value.replace /^\/+/, ""

# [dust bunny] exemption from avoid-sync-fs: ResolverRegistry requires
# synchronous match and resolve methods.
readHashesFile = ( filePath, fileCache ) ->
  if FS.existsSync filePath
    { mtimeMs } = FS.statSync filePath
    cached = fileCache.get filePath
    if ( cached? ) && ( cached.mtimeMs == mtimeMs )
      cached.hashes
    else
      content = FS.readFileSync filePath, "utf8"
      parsed = ( yaml.load content ) ? {}
      if !( isObject parsed )
        throw new Error "Invalid .sky/hashes.yaml in #{ filePath }"
      fileCache.set filePath, { mtimeMs, hashes: parsed }
      parsed
  else
    null

computeRelPath = ( baseDir, source, modulePath ) ->
  pkgDir = Path.resolve baseDir, modulePath
  sourceAbs = Path.resolve baseDir, source
  normalizeSlashes ( Path.relative pkgDir, sourceAbs )

isValidRelPath = ( relPath ) ->
  ( relPath? ) &&
  ( relPath.length > 0 ) &&
  !( relPath.startsWith ".." ) &&
  !( Path.isAbsolute relPath )

buildVersionKey = ( pkgName, version ) ->
  if ( isString version ) && ( version.length > 0 )
    "#{pkgName}@#{version}"
  else
    null

evaluateMatch = ({ hashes, relPath, pkgName, strict }) ->
  if hashes?[ relPath ]?
    true
  else if strict && ( relPath.startsWith "build/browser/" )
    if hashes?
      throw new Error "No hash for [ #{relPath} ] in [ #{pkgName} ]"
    else
      throw new Error "Missing .sky/hashes.yaml for [ #{pkgName} ]"
  else
    false

class SkyResolver
  @make: ( configuration = {}) ->
    Object.assign ( new @ ), ( normalizeConfiguration configuration ),
      compressible: false
      packageHashes: new Map()
      fileCache: new Map()
      activeBaseDir: null

  configure: ( configuration = {}) ->
    merged = {
      scope: @scope
      root: @root
      strict: @strict
      configuration...
    }
    if ( !( "origin" of configuration )) && ( @origin? )
      merged.origin = @origin
    Object.assign @, ( normalizeConfiguration merged )
    @packageHashes.clear()
    @fileCache.clear()
    @activeBaseDir = null
    @

  ensureDirMap: ( baseDir ) ->
    dirMap = @packageHashes.get baseDir
    if !dirMap?
      dirMap = new Map()
      @packageHashes.set baseDir, dirMap
    dirMap

  recordHashes: ({ baseDir, pkgName, version, hashes }) ->
    versionKey = buildVersionKey pkgName, version
    dirMap = @ensureDirMap baseDir
    value = hashes ? null
    if versionKey?
      dirMap.set versionKey, value
    dirMap.set pkgName, value
    return

  loadHashes: ( candidates ) ->
    found = null
    for candidate in candidates
      loaded = readHashesFile candidate, @fileCache
      if loaded?
        found = loaded
        break
    found

  getHashes: ({ pkgName, shortName, version }) ->
    baseDir = @activeBaseDir ? @root
    dirMap = @packageHashes.get baseDir
    versionKey = buildVersionKey pkgName, version
    if ( versionKey? ) && ( dirMap?.has versionKey )
      dirMap.get versionKey
    else if dirMap?.has pkgName
      dirMap.get pkgName
    else
      candidates = [
        Path.resolve baseDir, "..", shortName, ".sky/hashes.yaml"
        Path.resolve baseDir, shortName, ".sky/hashes.yaml"
        Path.resolve baseDir, ".sky/hashes.yaml"
      ]
      loaded = @loadHashes candidates
      if loaded?
        @recordHashes { baseDir, pkgName, version, hashes: loaded }
      loaded

  matchLocalModule: ( context, shortName, pkgName ) ->
    baseDir = Path.resolve ( context.cwd ? @root )
    @activeBaseDir = baseDir
    relPath = computeRelPath baseDir, context.source, context.module.path
    if !( isValidRelPath relPath )
      false
    else
      hashesPath = Path.resolve baseDir, context.module.path, ".sky/hashes.yaml"
      hashes = readHashesFile hashesPath, @fileCache
      @recordHashes
        baseDir: baseDir
        pkgName: pkgName
        version: context.module.version
        hashes: hashes
      evaluateMatch { hashes, relPath, pkgName, strict: @strict }

  match: ( context ) ->
    if !@origin?
      if @strict
        throw new Error "Sky resolver requires an origin when strict is true"
      else
        false
    else if ( context.source.includes "node_modules" ) ||
            !( isString context.module?.path )
      false
    else
      pkgName = getPackageName context.module
      shortName = getShortName pkgName, @scope
      if shortName?
        @matchLocalModule context, shortName, pkgName
      else
        false

  encode: ( descriptor ) ->
    AtlasURL.encode descriptor

  decode: ( url ) ->
    AtlasURL.decode url

  resolve: ( url ) ->
    if !@origin?
      throw new Error "Sky resolver requires a configured origin"
    { module, path } = @decode url
    if ( !module?.scope? ) || ( !module?.name? )
      throw new Error "Sky resolver requires scoped module in URL: #{ url }"
    pkgName = "#{module.scope}/#{module.name}"
    relPath = stripLeadingSlash ( path ? "" )
    if relPath.length == 0
      "#{@origin}/#{pkgName}/"
    else
      hashes = @getHashes
        pkgName: pkgName
        shortName: module.name
        version: module.version
      hash = hashes?[ relPath ]
      if ( isString hash ) && ( hash.length > 0 )
        "#{@origin}/#{pkgName}/#{hash}/#{relPath}"
      else
        throw new Error "No hash for [ #{relPath} ] in [ #{pkgName} ]"

export default SkyResolver
export { SkyResolver }
