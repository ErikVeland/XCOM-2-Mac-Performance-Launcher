import Foundation
import AppKit
import CoreGraphics

struct GameDisplay:Identifiable,Equatable {
    let id:String,name:String,index:Int,primary:Bool
    let width:Int,height:Int
}
@MainActor func connectedGameDisplays()->[GameDisplay] {
    // Feral's shipped displayRectList/displaySelect UI uses zero-based indices, with primary index 0.
    // NSScreen.screens has the menu-bar/primary display first, followed by the other connected screens.
    NSScreen.screens.enumerated().compactMap { index,screen in
        guard let number=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid=CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number.uint32Value))?.takeRetainedValue() else{return nil}
        let id=CFUUIDCreateString(nil,uuid) as String
        let d=CGDirectDisplayID(number.uint32Value)
        return GameDisplay(id:id,name:screen.localizedName,index:index,primary:CGDisplayIsMain(d) != 0,width:CGDisplayPixelsWide(d),height:CGDisplayPixelsHigh(d))
    }
}
func displayIndex(selection:String,connected:[GameDisplay],current:Int?) -> Int? {
    let primary=connected.first(where:{$0.primary}) ?? connected.first
    if selection.isEmpty {
        if let current,connected.contains(where:{$0.index==current}){return nil} // use current game preference as-is
        return primary?.index
    }
    return connected.first(where:{$0.id==selection})?.index ?? primary?.index
}
private let displaySetupPath="/registry/key[@name='HKEY_CURRENT_USER']/key[@name='Software']/key[@name='Feral Interactive']/key[@name='XCOM 2 WotC']/key[@name='Setup']/value[@name='SelectedDisplay']"
func selectedDisplayPreference(_ bytes:Data)throws->Int {
    let doc=try XMLDocument(data:bytes,options:[.nodeLoadExternalEntitiesNever])
    let values=try doc.nodes(forXPath:displaySetupPath)
    guard values.count==1,let value=values.first as? XMLElement,value.attribute(forName:"type")?.stringValue=="integer",let raw=value.stringValue,let index=Int(raw),index>=0,index<64 else{try fail("This game's display-selection preference is not recognised. No display setting changed.")}
    return index
}
func displayPreference(_ bytes:Data,target:Int)throws->Data {
    guard target>=0,target<64 else{try fail("Invalid display selection.")}
    let old=try selectedDisplayPreference(bytes)
    if old==target{return bytes}
    func token(_ n:Int)->Data{Data("<value name=\"SelectedDisplay\" type=\"integer\">\(n)</value>".utf8)}
    let before=token(old)
    guard let range=bytes.range(of:before),bytes.range(of:before,in:range.upperBound..<bytes.endIndex)==nil else{try fail("Game display preference is ambiguous. No display setting changed.")}
    var result=bytes;result.replaceSubrange(range,with:token(target))
    guard try selectedDisplayPreference(result)==target else{try fail("Display preference verification failed.")};return result
}
func applyDisplayInCopy(home:URL,index:Int?)throws {
    guard let index else{return}
    let prefs=path(home,gameSupportRelative+"/Preferences Data")
    guard canonicalPath(prefs)==canonicalPath(home)+"/"+gameSupportRelative+"/Preferences Data" else{try fail("Private display preferences resolve outside the profile.")}
    try file(prefs)
    let before=try Data(contentsOf:prefs),after=try displayPreference(before,target:index)
    if before != after{try after.write(to:prefs,options:.atomic)}
}
struct DisplaySession {
    struct State:Codable {let original:Int,target:Int}
    let marker:URL,home:URL
    var prefs:URL{path(home,gameSupportRelative+"/Preferences Data")}
    func settle()throws {
        guard fm.fileExists(atPath:marker.path) else{return}
        try file(marker);try file(prefs)
        let prior=try JSONDecoder().decode(State.self,from:Data(contentsOf:marker))
        let before=try Data(contentsOf:prefs),current=try selectedDisplayPreference(before)
        // Keep any intentional in-game display choice other than the launch override.
        if current==prior.target && current != prior.original {try applyDisplayInCopy(home:home,index:prior.original)}
        try fm.removeItem(at:marker)
    }
    func enable(_ index:Int?)throws {
        try settle();guard let index else{return}
        try file(prefs)
        let before=try Data(contentsOf:prefs),original=try selectedDisplayPreference(before)
        if original==index{return}
        try JSONEncoder().encode(State(original:original,target:index)).write(to:marker,options:.withoutOverwriting)
        do{try applyDisplayInCopy(home:home,index:index)}catch{try? fm.removeItem(at:marker);throw error}
    }
}
