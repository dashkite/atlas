import AJV from "ajv"
import FS from "node:fs"
import Path from "node:path"
import { URL } from "node:url"
import yaml from "js-yaml"
import { isObject, isString } from "@dashkite/joy/type"
import AtlasURL from "../url"

defaultOrigin = "https://modules.dashkite.com"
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
    origin = validateOrigin ( configuration.origin ? defaultOrigin )
    scope = configuration.scope ? defaultScope
    if !( scope.startsWith "@" )
      throw new Error "Sky resolver scope must start with '@': #{ scope }"
    root = Path.resolve ( configuration.root ? process.cwd() )
    strict = configuration.strict ? false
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

computeRelPath = ({ baseDir, source, module, pkgName, shortName }) ->
  if isString module?.path
    pkgDir = Path.resolve baseDir, module.path
    sourceAbs = Path.resolve baseDir, source
    normalizeSlashes ( Path.relative pkgDir, sourceAbs )
  else
    marker = "node_modules/#{pkgName}/"
    idx = source.indexOf marker
    if idx != -1
      normalizeSlashes ( source.slice idx + marker.length )
    else
      siblingDir = Path.resolve baseDir, "..", shortName
      sourceAbs = Path.resolve baseDir, source
      normalizeSlashes ( Path.relative siblingDir, sourceAbs )

collectMatchCandidates = ({ baseDir, source, module, pkgName, shortName }) ->
  candidates = []
  if isString module?.path
    candidates.push ( Path.resolve baseDir, module.path, ".sky/hashes.yaml" )
  else if source.includes "node_modules/#{pkgName}/"
    candidates.push (
      Path.resolve baseDir, "node_modules", pkgName, ".sky/hashes.yaml"
    )
  candidates.push ( Path.resolve baseDir, "..", shortName, ".sky/hashes.yaml" )
  candidates

isValidRelPath = ( relPath ) ->
  ( relPath? ) &&
  ( relPath.length > 0 ) &&
  !( relPath.startsWith ".." ) &&
  !( Path.isAbsolute relPath )

buildHashKey = ({ baseDir, pkgName, modulePath }) ->
  "#{baseDir}\0#{pkgName}\0#{modulePath}"

buildVersionKey = ( pkgName, version ) ->
  if ( isString version ) && ( version.length > 0 )
    "#{pkgName}@#{version}"
  else
    null

class SkyResolver
  @make: ( configuration = {}) ->
    Object.assign ( new @ ), ( normalizeConfiguration configuration ),
      compressible: false
      hashes: new Map()
      packageHashes: new Map()
      fileCache: new Map()
      activeBaseDir: null

  ensureDirMap: ( baseDir ) ->
    dirMap = @packageHashes.get baseDir
    if !dirMap?
      dirMap = new Map()
      @packageHashes.set baseDir, dirMap
    dirMap

  recordHashes: ({ baseDir, pkgName, version, modulePath, hashes }) ->
    hashKey = buildHashKey { baseDir, pkgName, modulePath }
    versionKey = buildVersionKey pkgName, version
    dirMap = @ensureDirMap baseDir
    if hashes?
      @hashes.set hashKey, hashes
      if versionKey?
        dirMap.set versionKey, hashes
      dirMap.set pkgName, hashes
    else
      @hashes.delete hashKey
      if versionKey?
        dirMap.set versionKey, null
      dirMap.delete pkgName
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
        Path.resolve baseDir, "node_modules", pkgName, ".sky/hashes.yaml"
        Path.resolve baseDir, "..", shortName, ".sky/hashes.yaml"
        Path.resolve baseDir, ".sky/hashes.yaml"
      ]
      loaded = @loadHashes candidates
      if loaded?
        targetDirMap = @ensureDirMap baseDir
        if versionKey?
          targetDirMap.set versionKey, loaded
        targetDirMap.set pkgName, loaded
      loaded

  match: ( context ) ->
    pkgName = getPackageName context.module
    shortName = getShortName pkgName, @scope
    if !shortName?
      false
    else
      baseDir = Path.resolve ( context.cwd ? @root )
      @activeBaseDir = baseDir
      modulePath = context.module?.path ? ""
      version = context.module?.version
      relPath = computeRelPath {
        baseDir
        source: context.source
        module: context.module
        pkgName
        shortName
      }
      if !( isValidRelPath relPath )
        false
      else
        candidates = collectMatchCandidates {
          baseDir
          source: context.source
          module: context.module
          pkgName
          shortName
        }
        hashes = @loadHashes candidates
        @recordHashes { baseDir, pkgName, version, modulePath, hashes }
        if hashes?[ relPath ]?
          true
        else if @strict && ( relPath.startsWith "build/browser/" )
          if hashes?
            throw new Error "No hash for [ #{relPath} ] in [ #{pkgName} ]"
          else
            throw new Error "Missing .sky/hashes.yaml for [ #{pkgName} ]"
        else
          false

  encode: ( descriptor ) ->
    AtlasURL.encode descriptor

  decode: ( url ) ->
    AtlasURL.decode url

  resolve: ( url ) ->
    { module, path } = @decode url
    if ( !module?.scope? ) || ( !module?.name? )
      throw new Error "Sky resolver requires scoped module in URL: #{ url }"
    pkgName = "#{module.scope}/#{module.name}"
    relPath = stripLeadingSlash ( path ? "" )
    hashes = @getHashes {
      pkgName
      shortName: module.name
      version: module.version
    }
    hash = hashes?[ relPath ]
    if ( isString hash ) && ( hash.length > 0 )
      "#{@origin}/#{module.scope}/#{module.name}/#{hash}/#{relPath}"
    else
      throw new Error "No hash for [ #{relPath} ] in [ #{pkgName} ]"

export default SkyResolver
export { SkyResolver }
