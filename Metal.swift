import Foundation

enum GameProfile:String,CaseIterable,Identifiable {
    case stock="Stock"
    case resource="Optimised Intel"
    case metal="Optimised Metal"
    var id:String{rawValue}
    var summary:String {
        switch self {
        case .stock: "Original Feral executable and renderer."
        case .resource: "Verified RequestResources loading patch; original renderer."
        case .metal: "Resource patch, five loading and stability hooks, and Feral’s own Metal renderer (Apple silicon beta)."
        }
    }
}
enum MetalSetting:String,Codable {case absent,off,on}
private let configXPath="/registry/key[@name='HKEY_CURRENT_USER']/key[@name='Software']/key[@name='IndirectX']/key[@name='Direct3D']/key[@name='Config']"
func preferenceState(_ bytes:Data)throws->(MetalSetting,String) {
    let doc=try XMLDocument(data:bytes,options:[.nodeLoadExternalEntitiesNever])
    let configs=try doc.nodes(forXPath:configXPath)
    guard configs.count==1,let config=configs[0] as? XMLElement else{try fail("Feral Direct3D preference path is missing or ambiguous.")}
    let anchors=config.elements(forName:"value").filter{$0.attribute(forName:"name")?.stringValue=="UseMTGL"}
    guard anchors.count==1,anchors[0].attribute(forName:"type")?.stringValue=="integer",let anchor=anchors[0].stringValue,["0","1"].contains(anchor) else{try fail("Feral renderer preferences are not recognised.")}
    let values=config.elements(forName:"value").filter{$0.attribute(forName:"name")?.stringValue=="UseMetal"}
    if values.isEmpty{return (.absent,anchor)}
    guard values.count==1,values[0].attribute(forName:"type")?.stringValue=="integer",let value=values[0].stringValue,["0","1"].contains(value) else{try fail("UseMetal preference is missing or ambiguous.")}
    return (value=="1" ? .on:.off,anchor)
}
func renderPreference(_ input:Data,target:MetalSetting)throws->Data {
    let (old,anchorValue)=try preferenceState(input)
    if old==target{return input}
    guard String(data:input,encoding:.utf8) != nil else{try fail("Unsupported preference encoding.")}
    var result=input
    func line(_ name:String,_ value:String)->Data{Data(("<value name=\""+name+"\" type=\"integer\">"+value+"</value>").utf8)}
    func unique(_ token:Data)throws->Range<Int> {
        guard let range=result.range(of:token),result.range(of:token,in:range.upperBound..<result.endIndex)==nil else{try fail("Ambiguous renderer preference bytes.")}
        return range
    }
    if old == .absent {
        let anchor=line("UseMTGL",anchorValue),r=try unique(anchor)
        let start=result[..<r.lowerBound].lastIndex(of:10).map{$0+1} ?? result.startIndex
        let indent=result[start..<r.lowerBound]
        guard indent.allSatisfy({$0==32 || $0==9}) else{try fail("Unexpected preference layout.")}
        let newline=result.range(of:Data([13,10])) != nil ? Data([13,10]):Data([10])
        var replacement=line("UseMetal",target == .on ? "1":"0")
        replacement.append(newline);replacement.append(contentsOf:indent);replacement.append(anchor)
        result.replaceSubrange(r,with:replacement)
    } else {
        let r=try unique(line("UseMetal",old == .on ? "1":"0"))
        if target == .absent {
            let start=result[..<r.lowerBound].lastIndex(of:10).map{$0+1} ?? result.startIndex
            let indent=result[start..<r.lowerBound]
            guard indent.allSatisfy({$0==32 || $0==9}),let nl=result[r.upperBound...].firstIndex(of:10),result[r.upperBound..<nl].allSatisfy({$0==13 || $0==32 || $0==9}) else{try fail("Cannot safely remove renderer preference after the game changed its format.")}
            result.removeSubrange(start..<nl+1)
        } else {result.replaceSubrange(r,with:line("UseMetal",target == .on ? "1":"0"))}
    }
    guard try preferenceState(result).0==target else{try fail("Renderer preference verification failed.")}
    return result
}
struct MetalAccelerator {
    static let parts="alloc,find,loc,read,metal"
    let library:URL
    static func require(bundle:Bundle = .main)throws->MetalAccelerator {
        #if arch(arm64)
        guard let framework=bundle.privateFrameworksURL,let seal=bundle.url(forResource:"MetalAccelerator",withExtension:"sha256") else{try fail("This build does not contain the source-backed Metal accelerator.")}
        let lib=path(framework,"XCOM2MetalAccelerator.dylib")
        try file(lib);try file(seal)
        let expected=try String(contentsOf:seal,encoding:.utf8).trimmingCharacters(in:.whitespacesAndNewlines)
        guard expected.range(of:"^[0-9a-f]{64}$",options:.regularExpression) != nil,try hashFile(lib)==expected else{try fail("Metal accelerator integrity verification failed.")}
        return MetalAccelerator(library:lib)
        #else
        try fail("Optimised Metal is currently supported only for Apple silicon via Rosetta.")
        #endif
    }
    static var available:Bool {(try? require()) != nil}
    func command(executable:URL,logDirectory:URL)throws->[String] {
        guard logDirectory.path.utf8.count<900 else{try fail("Metal diagnostic folder path is too long.")}
        // DYLD is restricted to the verified, unsigned local game executable in its existing sandbox.
        return ["/usr/bin/env","DYLD_INSERT_LIBRARIES="+library.path,"X2A="+Self.parts,"X2A_DIR="+logDirectory.path,executable.path]
    }
}
func applyMetalInCopy(_ support:URL)throws {
    let prefs=path(support,"Preferences Data")
    try file(prefs)
    let bytes=try Data(contentsOf:prefs)
    let result=try renderPreference(bytes,target:.on)
    if result != bytes{try result.write(to:prefs,options:.atomic)}
}
struct RendererSession {
    let marker:URL
    let preferences:URL
    func settle()throws {
        guard fm.fileExists(atPath:marker.path) else{return}
        try file(marker);try file(preferences)
        let saved=try JSONDecoder().decode(MetalSetting.self,from:Data(contentsOf:marker))
        let current=try Data(contentsOf:preferences)
        let state=try preferenceState(current).0
        guard state == .on || state==saved else{try fail("The private renderer setting changed unexpectedly. Resolve it before starting another profile.")}
        let restored=try renderPreference(current,target:saved)
        if restored != current{try restored.write(to:preferences,options:.atomic)}
        try fm.removeItem(at:marker)
    }
    func enable()throws {
        try settle()
        try file(preferences)
        let bytes=try Data(contentsOf:preferences)
        let initial=try preferenceState(bytes).0
        let changed=try renderPreference(bytes,target:.on)
        try JSONEncoder().encode(initial).write(to:marker,options:.withoutOverwriting)
        if changed != bytes{try changed.write(to:preferences,options:.atomic)}
    }
}
