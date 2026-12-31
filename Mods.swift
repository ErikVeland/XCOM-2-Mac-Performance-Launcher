import Foundation

let modConfigRelative=campaignRelative+"/Config/XComModOptions.ini"
func modKey(_ s:String)->String{s.lowercased()}
func orderedMods(_ ids:[String])->[String]{var seen=Set<String>();return ids.filter{seen.insert(modKey($0)).inserted}}
enum ModType:String,CaseIterable {
    case customisation="Soldier customisation",voice="Voice",interface="Interface",fixes="Fixes",enemies="Enemies",items="Items",weapons="Weapons",maps="Maps",classes="Soldier classes",armour="Armour",facilities="Facilities",photo="Photo mode",gameplay="Gameplay",unknown="Uncategorised"
    var icon:String{switch self{case .customisation:"person.crop.circle";case .voice:"waveform";case .interface:"macwindow";case .fixes:"wrench.and.screwdriver";case .enemies:"person.3";case .items:"shippingbox";case .weapons:"scope";case .maps:"map";case .classes:"person.badge.shield.checkmark";case .armour:"shield";case .facilities:"building.2";case .photo:"camera";case .gameplay:"gamecontroller";case .unknown:"questionmark.folder"}}
    static func fromTags(_ tags:String?)->ModType {
        let values=Set((tags ?? "").split(separator:",").map{$0.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()})
        let exact:[(ModType,String)]=[(.voice,"voice"),(.customisation,"soldier customization"),(.interface,"ui"),(.fixes,"bugfix"),(.fixes,"modfix"),(.maps,"map"),(.classes,"soldier class"),(.weapons,"weapon"),(.armour,"armor"),(.items,"item"),(.enemies,"alien"),(.facilities,"facility"),(.photo,"photobooth"),(.gameplay,"gameplay")]
        return exact.first(where:{values.contains($0.1)})?.0 ?? .unknown
    }
}
struct ModEntry:Identifiable {
    let id:String
    let title:String
    let source:String
    let tags:String?
    let requiresWotC:Bool?
    let version:String?
    let ambiguous:Bool
    var details=ModDetails()
    var type:ModType{ModType.fromTags(tags)}
}
struct ModPreset:Codable,Identifiable {
    let id:UUID
    var name:String
    var ids:[String]
    var workshopTitles:[String:String]? = nil
}
struct ModSelection:Sendable {
    let ids:[String]
    var digest:String{hash(Data(ids.map(modKey).joined(separator:"\n").utf8))}
}
struct ModConfig {
    let original:Data
    let lines:[String]
    let newline:String
    let bom:Bool
    let section:Range<Int>
    let active:[Int]
    let ids:[String]
    init(_ data:Data)throws {
        original=data
        bom=data.starts(with:[0xef,0xbb,0xbf])
        let body=bom ? Data(data.dropFirst(3)):data
        guard let text=String(data:body,encoding:.utf8) else{try fail("Mod options are not UTF-8. Existing configuration retained.")}
        newline=text.contains("\r\n") ? "\r\n":"\n"
        let parsed=text.components(separatedBy:newline)
        guard !parsed.contains(where:{$0.contains("\r") || $0.contains("\n")}) else{try fail("Mixed line endings in mod options. Existing configuration retained.")}
        lines=parsed
        let headings=parsed.indices.filter{parsed[$0].trimmingCharacters(in:.whitespaces).hasPrefix("[")}
        let sections=headings.filter{parsed[$0].trimmingCharacters(in:.whitespaces).lowercased()=="[engine.xcommodoptions]"}
        guard sections.count==1,let first=sections.first else{try fail("Expected exactly one Engine.XComModOptions section. Existing configuration retained.")}
        section=(first+1)..<(headings.first(where:{$0>first}) ?? parsed.count)
        var found=[Int](),names=[String]()
        for index in section {
            let line=parsed[index].trimmingCharacters(in:.whitespaces)
            let fragments=line.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
            guard let key=fragments.first?.trimmingCharacters(in:.whitespaces).lowercased() else{continue}
            if ["+activemods","-activemods",".activemods","!activemods"].contains(key){try fail("Unsupported mod array directive in mod options. Existing configuration retained.")}
            guard key=="activemods" else{continue}
            guard fragments.count==2 else{try fail("Malformed active mod entry.")}
            let id=fragments[1].trimmingCharacters(in:.whitespaces)
            guard validModID(id) else{try fail("Malformed active mod identifier.")}
            found.append(index);names.append(id)
        }
        active=found;ids=orderedMods(names)
    }
    func replacing(_ requested:[String])throws->Data {
        guard requested.allSatisfy(validModID) else{try fail("Invalid mod identifier.")}
        let wanted=orderedMods(requested)
        if ids==wanted && active.count==ids.count{return original}
        let indexes=Set(active)
        let insertion=active.first ?? section.lowerBound
        var result=[String]()
        for index in 0...lines.count {
            if index==insertion {result += wanted.map{"ActiveMods="+$0}}
            if index<lines.count && !indexes.contains(index){result.append(lines[index])}
        }
        var output=bom ? Data([0xef,0xbb,0xbf]):Data()
        output.append(Data(result.joined(separator:newline).utf8))
        guard try ModConfig(output).ids==wanted else{try fail("Mod options round-trip mismatch.")}
        return output
    }
}
func validModID(_ id:String)->Bool{!id.isEmpty && id.utf8.count<=512 && !id.unicodeScalars.contains{CharacterSet.controlCharacters.contains($0)} && !id.contains("=") && !id.contains("/") && !id.contains("\\")}
struct ModInventory {
    let enabled:[String]
    let entries:[ModEntry]
    func missing(_ selected:[String])->[String] {let resolved=Set(entries.filter{!$0.ambiguous}.map{modKey($0.id)});return selected.filter{!resolved.contains(modKey($0))}}
    static func read(game:URL,support:URL)throws->ModInventory {
        let config=path(support,modConfigRelative)
        let enabled=try ModConfig(Data(contentsOf:config)).ids
        let gameRoot=game.deletingLastPathComponent(),library=gameRoot.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let workshop=Array(Set(steamLibraries()+[library])).sorted{$0.path<$1.path}.map{(path($0,"steamapps/workshop/content/268500"),"Steam Workshop")}
        let roots=workshop+[(path(support,campaignRelative+"/Mods"),"Local"),(path(gameRoot,"XCOM2Data/xcomgame/Mods"),"Local"),(path(gameRoot,"XCOM2Data/xcom2-warofthechosen/xcomgame/Mods"),"Local")]
        var groups=[String:[ModEntry]](),seen=Set<String>()
        for (root,source) in roots {
            guard let folders=try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.isDirectoryKey,.isRegularFileKey],options:[.skipsHiddenFiles]) else{continue}
            let files=folders.flatMap{folder->[URL] in
                if folder.pathExtension.lowercased()=="xcommod"{return [folder]}
                guard beneath(folder,root),(try? folder.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]).isDirectory)==true else{return []}
                return (try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey],options:[.skipsHiddenFiles])) ?? []
            }.filter{$0.pathExtension.lowercased()=="xcommod"}.sorted{$0.path<$1.path}
            for f in files {
                guard beneath(f,root),seen.insert(canonicalPath(f)).inserted,validModID(f.deletingPathExtension().lastPathComponent),let size=try? f.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=1024*1024,let data=try? Data(contentsOf:f),data.count<=1024*1024,let raw=String(data:data,encoding:.utf8) else{continue}
                let id=f.deletingPathExtension().lastPathComponent
                var fields=[String:String]()
                for line in raw.components(separatedBy:.newlines) {
                    let pieces=line.split(separator:"=",maxSplits:1)
                    if pieces.count==2{fields[pieces[0].trimmingCharacters(in:.whitespaces).lowercased()]=pieces[1].trimmingCharacters(in:.whitespaces)}
                }
                let flag=fields["requiresxpack"].flatMap{v in v.lowercased()=="true" ? true : v.lowercased()=="false" ? false:nil}
                let details=readModDetails(raw:raw,descriptor:f,root:root,source:source,fields:fields)
                groups[modKey(id),default:[]].append(ModEntry(id:id,title:fields["title"].flatMap{$0.isEmpty ? nil:$0} ?? id,source:source,tags:fields["tags"],requiresWotC:flag,version:fields["version"],ambiguous:false,details:details))
            }
        }
        let entries=groups.values.compactMap{values->ModEntry? in guard let e=values.first else{return nil};return ModEntry(id:e.id,title:e.title,source:e.source,tags:e.tags,requiresWotC:e.requiresWotC,version:e.version,ambiguous:values.count>1,details:values.count==1 ? e.details:ModDetails())}.sorted{a,b in let comparison=a.title.localizedStandardCompare(b.title);return comparison == .orderedSame ? a.id<b.id:comparison == .orderedAscending}
        return ModInventory(enabled:enabled,entries:entries)
    }
}
func applyPrivateMods(_ selection:ModSelection,home:URL)throws {
    let config=path(home,gameSupportRelative+"/"+modConfigRelative)
    guard beneath(config,home),canonicalPath(config)==canonicalPath(home)+"/"+gameSupportRelative+"/"+modConfigRelative else{try fail("Private mod options resolve outside their expected profile. No configuration was changed.")}
    try file(config)
    let before=try Data(contentsOf:config)
    let after=try ModConfig(before).replacing(selection.ids)
    if before != after {try after.write(to:config,options:.atomic);guard try Data(contentsOf:config)==after else{try fail("Private mod configuration could not be verified.")}}
}

func startupArguments(_ skip:Bool)->[String]{skip ? ["-nostartupmovies"]:[]}
func removeInheritedStartupFlag(_ input:Data)throws->Data {
    let doc=try XMLDocument(data:input,options:[.nodeLoadExternalEntitiesNever])
    let nodes=try doc.nodes(forXPath:"//value[@name='ExtraCommandLine']")
    guard nodes.count<=1 else{try fail("Ambiguous private command-line preference.")}
    guard let node=nodes.first as? XMLElement,let value=node.stringValue else{return input}
    let tokens=value.split(whereSeparator:{$0.isWhitespace})
    guard tokens.contains(where:{$0.lowercased()=="-nostartupmovies"}) else{return input}
    guard !value.contains("\"") && !value.contains("'") && !value.contains("&") && !value.contains("<") && !value.contains(">") else{try fail("Private command-line preference uses unsupported quoting. Startup flag was not changed.")}
    let replacement=tokens.filter{$0.lowercased() != "-nostartupmovies"}.joined(separator:" ")
    let prefix="<value name=\"ExtraCommandLine\" type=\"string\">",suffix="</value>"
    let token=Data((prefix+value+suffix).utf8)
    guard let range=input.range(of:token),input.range(of:token,in:range.upperBound..<input.endIndex)==nil else{try fail("Private command-line preference format not recognised.")}
    var output=input;output.replaceSubrange(range,with:Data((prefix+replacement+suffix).utf8))
    let result=try XMLDocument(data:output,options:[.nodeLoadExternalEntitiesNever])
    guard try result.nodes(forXPath:"//value[@name='ExtraCommandLine']").first?.stringValue==replacement else{try fail("Private startup option verification failed.")}
    return output
}
func applyPrivateStartupOption(home:URL,skip:Bool)throws {
    guard !skip else{return}
    let prefs=path(home,gameSupportRelative+"/Preferences Data")
    guard canonicalPath(prefs)==canonicalPath(home)+"/"+gameSupportRelative+"/Preferences Data" else{try fail("Private preferences resolve outside their expected profile.")}
    try file(prefs)
    let before=try Data(contentsOf:prefs),after=try removeInheritedStartupFlag(before)
    if before != after{try after.write(to:prefs,options:.atomic)}
}


// Read-only metadata: CHModDependency uses DLCNames (descriptor filenames), not DLCIdentifiers.
// https://x2communitycore.github.io/X2WOTCCommunityHighlander/misc/ModDependencyCheck/
struct ModDependency {
    var owner:String
    var required:[String]=[]
    var incompatible:[String]=[]
    var ignoreRequired:[String]=[]
    var ignoreIncompatible:[String]=[]
}
struct ModOverride {let base:String;let replacement:String}
struct ModPreviewReference {
    let folder:URL
    let fileName:String
}
struct ModDetails {
    var workshopID:String?
    var preview:ModPreviewReference?
    var description:String=""
    var dependencies:[ModDependency]=[]
    var overrides:[ModOverride]=[]
    var notes:[String]=[]
}
func safeWorkshopID(_ raw:String?)->String? {
    guard let raw,raw.utf8.count<=20,!raw.isEmpty,raw.allSatisfy({$0.isASCII && $0.isNumber}),let number=UInt64(raw),number>0 else{return nil}
    return String(number)
}
func workshopReference(_ id:String)->String{"workshop:"+id}
func workshopReferenceID(_ value:String)->String?{guard value.hasPrefix("workshop:") else{return nil};return safeWorkshopID(String(value.dropFirst(9)))}
extension ModInventory {
    func resolvedWorkshopReference(_ id:String)->String {
        guard let wid=workshopReferenceID(id) else{return id}
        let matches=entries.filter{!$0.ambiguous && $0.details.workshopID==wid}
        return matches.count==1 ? matches[0].id:id
    }
    func resolveWorkshopReferences(_ ids:[String])->[String]{orderedMods(ids.map(resolvedWorkshopReference))}
}
let modPreviewLimit=8*1024*1024
func verifiedPreviewURL(_ reference:ModPreviewReference)->URL? {
    let name=reference.fileName
    guard validModID(name),["jpg","jpeg","png","webp"].contains(URL(fileURLWithPath:name).pathExtension.lowercased()) else{return nil}
    let file=path(reference.folder,name)
    guard canonicalPath(file)==canonicalPath(reference.folder)+"/"+name,
          let values=try? file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
          values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size>0,size<=modPreviewLimit else{return nil}
    return file
}
func discoverModPreview(folder:URL,descriptorImage:String?)->ModPreviewReference? {
    let candidates=(try? fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey],options:[.skipsHiddenFiles])) ?? []
    let actual=candidates.map{ModPreviewReference(folder:folder,fileName:$0.lastPathComponent)}.filter{verifiedPreviewURL($0) != nil}
    if let raw=descriptorImage?.trimmingCharacters(in:CharacterSet(charactersIn:"\"")),validModID(raw) {
        let matches=actual.filter{$0.fileName.lowercased()==raw.lowercased()}
        if matches.count==1{return matches[0]}
    }
    let standard=Set(["modpreview","mod preview"].flatMap{stem in ["jpg","jpeg","png","webp"].map{stem+"."+$0}})
    let matches=actual.filter{standard.contains($0.fileName.lowercased())}
    return matches.count==1 ? matches[0]:nil
}
func boundedModText(_ url:URL,root:URL,limit:Int=512*1024)->String? {
    guard beneath(url,root),canonicalPath(url)==canonicalPath(root)+"/"+String(url.path.dropFirst(root.path.count+1)),let values=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]),values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size<=limit,let data=try? Data(contentsOf:url),data.count<=limit else{return nil}
    return String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16)
}
func iniIdentifier(_ raw:Substring)->String? {
    let text=raw.trimmingCharacters(in:.whitespaces)
    guard text.first=="\"" else{return nil}
    let tail=text.dropFirst()
    guard let end=tail.firstIndex(of:"\"") else{return nil}
    let remainder=tail[tail.index(after:end)...].trimmingCharacters(in:.whitespaces)
    let id=String(tail[..<end])
    guard (remainder.isEmpty || remainder.hasPrefix(";")),validModID(id) else{return nil}
    return id
}
func parseDependencies(_ text:String)->[ModDependency] {
    var result:[ModDependency]=[],current:ModDependency?
    for raw in text.components(separatedBy:.newlines) {
        let line=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !line.hasPrefix(";"),!line.hasPrefix("#") else{continue}
        if line.hasPrefix("[") {
            if let current{result.append(current)}
            current=nil
            let suffix=" CHModDependency]"
            guard line.lowercased().hasSuffix(suffix.lowercased()) else{continue}
            let owner=String(line.dropFirst().dropLast(suffix.count))
            if validModID(owner){current=ModDependency(owner:owner)}
            continue
        }
        guard current != nil else{continue}
        let split=line.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
        guard split.count==2,let id=iniIdentifier(split[1]) else{continue}
        switch split[0].trimmingCharacters(in:.whitespaces).lowercased() {
        case "+requiredmods":current?.required.append(id)
        case "+incompatiblemods":current?.incompatible.append(id)
        case "+ignorerequiredmods":current?.ignoreRequired.append(id)
        case "+ignoreincompatiblemods":current?.ignoreIncompatible.append(id)
        default:break
        }
    }
    if let current{result.append(current)}
    return result
}
func parseOverrides(_ text:String)->[ModOverride] {
    let pattern=#"^\s*\+ModClassOverrides\s*=\s*\(\s*BaseGameClass\s*=\s*"([^"]+)"\s*,\s*ModClass\s*=\s*"([^"]+)"\s*\)\s*(?:;.*)?$"#
    let regex=try! NSRegularExpression(pattern:pattern,options:.caseInsensitive)
    var correct=false,result:[ModOverride]=[]
    for line in text.components(separatedBy:.newlines) {
        let clean=line.trimmingCharacters(in:.whitespacesAndNewlines)
        if clean.hasPrefix("["){correct=clean.lowercased()=="[engine.engine]";continue}
        guard correct,let match=regex.firstMatch(in:line,range:NSRange(line.startIndex...,in:line)),let a=Range(match.range(at:1),in:line),let b=Range(match.range(at:2),in:line) else{continue}
        result.append(ModOverride(base:String(line[a]),replacement:String(line[b])))
    }
    return result
}
func readModDetails(raw:String,descriptor:URL,root:URL,source:String,fields:[String:String])->ModDetails {
    var result=ModDetails()
    let folder=descriptor.deletingLastPathComponent()
    if source=="Steam Workshop",let id=safeWorkshopID(fields["publishedfileid"]),folder.lastPathComponent==id{result.workshopID=id}
    // Descriptions may wrap across lines: stop at recognised descriptor keys only.
    let stop=Set(["title","publishedfileid","requiresxpack","tags","contentimage","version","description"])
    var inDescription=false,lines:[String]=[]
    for line in raw.components(separatedBy:.newlines) {
        let pieces=line.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
        if pieces.count==2,stop.contains(pieces[0].trimmingCharacters(in:.whitespaces).lowercased()) {
            inDescription=pieces[0].trimmingCharacters(in:.whitespaces).lowercased()=="description"
            if inDescription{lines.append(String(pieces[1]))}
        } else if inDescription{lines.append(line)}
    }
    result.description=String(lines.joined(separator:"\n").prefix(24000)).trimmingCharacters(in:.whitespacesAndNewlines)
    guard beneath(folder,root) else{return result}
    result.preview=discoverModPreview(folder:folder,descriptorImage:fields["contentimage"])
    let game=path(folder,"Config/XComGame.ini"),engine=path(folder,"Config/XComEngine.ini")
    if let t=boundedModText(game,root:folder){result.dependencies=parseDependencies(t)}
    if let t=boundedModText(engine,root:folder){result.overrides=parseOverrides(t)}
    return result
}
struct ModCheck:Identifiable {
    let kind:String
    let owner:String
    let related:String
    let message:String
    var fixEnable:String?
    var id:String{kind+"|"+modKey(owner)+"|"+modKey(related)}
}
extension ModInventory {
    func checks(_ selection:[String])->[ModCheck] {
        let active=Set(selection.map(modKey))
        let installed=Dictionary(uniqueKeysWithValues:entries.filter{!$0.ambiguous}.map{(modKey($0.id),$0)})
        let enabled=entries.filter{active.contains(modKey($0.id)) && !$0.ambiguous}
        var checks=[ModCheck]()
        for id in missing(selection) {checks.append(ModCheck(kind:"Missing or ambiguous",owner:id,related:"",message:"No unique installed descriptor resolves this active mod."))}
        let declarations=enabled.flatMap{$0.details.dependencies}.filter{active.contains(modKey($0.owner))}
        let ignoredRequired=Set(declarations.flatMap{$0.ignoreRequired}.map(modKey)),ignoredConflict=Set(declarations.flatMap{$0.ignoreIncompatible}.map(modKey))
        for decl in declarations {
            for id in orderedMods(decl.required) where !active.contains(modKey(id)) && !ignoredRequired.contains(modKey(id)) {
                let installedMod=installed[modKey(id)]
                let available=installedMod != nil
                checks.append(ModCheck(kind:available ? "Required mod disabled":"Requirement unresolved",owner:decl.owner,related:id,message:available ? "An enabled mod declares this installed mod as required.":"Declared requirement is not in the active mod list. Official DLC and runtime-only identities require separate verification.",fixEnable:available ? installedMod?.id:nil))
            }
            for id in orderedMods(decl.incompatible) where active.contains(modKey(id)) && !ignoredConflict.contains(modKey(id)) {
                checks.append(ModCheck(kind:"Declared conflict",owner:decl.owner,related:id,message:"The enabled mod declares this other mod incompatible."))
            }
        }
        var overrides:[String:[(String,ModOverride)]]=[:]
        for entry in enabled {
            for override in entry.details.overrides {overrides[modKey(override.base),default:[]].append((entry.id,override))}
        }
        for values in overrides.values {
            let owners=orderedMods(values.map{$0.0})
            guard owners.count>1,Set(values.map{modKey($0.1.replacement)}).count>1,let base=values.first?.1.base else{continue}
            checks.append(ModCheck(kind:"Potential class conflict",owner:owners.sorted().joined(separator:", "),related:base,message:"Several active mods declare different replacements for the same class; review intentional overrides."))
        }
        for entry in enabled where entry.requiresWotC==false {checks.append(ModCheck(kind:"Edition review",owner:entry.id,related:"",message:"Descriptor does not require War of the Chosen. This alone does not prove incompatibility."))}
        var seen=Set<String>()
        return checks.filter{seen.insert($0.id).inserted}.sorted{($0.kind,$0.owner,$0.related)<($1.kind,$1.owner,$1.related)}
    }
}

struct SharedModPreset:Codable,Identifiable {
    var id:String{hash(Data((name+"\n"+ids.joined(separator:"\n")).utf8))}
    let schema:Int
    let name:String
    let ids:[String]
    init(name:String,ids:[String]){schema=1;self.name=name;self.ids=orderedMods(ids)}
    static func decode(_ data:Data)throws->SharedModPreset {
        guard data.count<=1024*1024 else{try fail("Profile file is too large.")}
        let p=try JSONDecoder().decode(Self.self,from:data)
        guard p.schema==1,!p.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,p.name.count<=120,p.ids.count<=5000,p.ids.allSatisfy(validModID) else{try fail("Unsupported or invalid mod profile.")}
        return Self(name:p.name,ids:p.ids)
    }
}
struct ModAnnotation:Codable {
    var labels=""
    var note=""
    var broken=false
}
struct PresetSnapshot {
    let label:String
    let presets:[ModPreset]
    let selection:String
}


struct ModImportRow:Identifiable {
    let order:Int
    let modID:String
    let title:String
    let unresolved:Bool
    var id:Int{order}
}
struct ModImportReview {
    let rows:[ModImportRow]
    let checks:[ModCheck]
    init(profile:SharedModPreset,inventory:ModInventory) {
        let resolved=Dictionary(uniqueKeysWithValues:inventory.entries.filter{!$0.ambiguous}.map{(modKey($0.id),$0.title)})
        let ids=inventory.resolveWorkshopReferences(profile.ids)
        rows=ids.enumerated().map{index,id in
            ModImportRow(order:index+1,modID:id,title:resolved[modKey(id)] ?? id,unresolved:resolved[modKey(id)]==nil)
        }
        checks=inventory.checks(ids)
    }
}
