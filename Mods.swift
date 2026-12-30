import Foundation

let modConfigRelative=campaignRelative+"/Config/XComModOptions.ini"
func modKey(_ s:String)->String{s.lowercased()}
func orderedMods(_ ids:[String])->[String]{var seen=Set<String>();return ids.filter{seen.insert(modKey($0)).inserted}}
struct ModEntry:Identifiable {
    let id:String
    let title:String
    let source:String
    let tags:String?
    let requiresWotC:Bool?
    let version:String?
    let ambiguous:Bool
}
struct ModPreset:Codable,Identifiable {
    let id:UUID
    var name:String
    var ids:[String]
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
                groups[modKey(id),default:[]].append(ModEntry(id:id,title:fields["title"].flatMap{$0.isEmpty ? nil:$0} ?? id,source:source,tags:fields["tags"],requiresWotC:flag,version:fields["version"],ambiguous:false))
            }
        }
        let entries=groups.values.compactMap{values->ModEntry? in guard let e=values.first else{return nil};return ModEntry(id:e.id,title:e.title,source:e.source,tags:e.tags,requiresWotC:e.requiresWotC,version:e.version,ambiguous:values.count>1)}.sorted{a,b in let comparison=a.title.localizedStandardCompare(b.title);return comparison == .orderedSame ? a.id<b.id:comparison == .orderedAscending}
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
