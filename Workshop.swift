import Foundation

// Public, unsigned Steam Web API metadata only. Never use account tokens or subscribe/install.
struct WorkshopItem: Codable, Identifiable, Sendable {
    let id:String
    let title:String
    var experience:WorkshopExperience? = nil
    var difficulty:WorkshopDifficulty? = nil
    var evidence:String? = nil
    var preview:String? = nil
    var description:String? = nil
    var previewURL:URL?{safeWorkshopPreviewURL(preview)}
    var url:URL{URL(string:"https://steamcommunity.com/sharedfiles/filedetails/?id="+id)!}
}
func safeWorkshopPreviewURL(_ raw:String?)->URL? {
    guard let raw,raw.count<=2048,let parts=URLComponents(string:raw),parts.scheme?.lowercased()=="https",
          let host=parts.host?.lowercased(),["images.steamusercontent.com","steamuserimages-a.akamaihd.net","steamusercontent-a.akamaihd.net"].contains(host),
          parts.user==nil,parts.password==nil,parts.port==nil,parts.path.hasPrefix("/ugc/"),!parts.path.contains("..") else{return nil}
    return parts.url
}
enum WorkshopExperience:String,Codable,CaseIterable,Sendable {
    case vanilla="Vanilla & QoL",tactical="Tactical Overhauls",hardcore="Hardcore Challenges",longWar="Long War",cosmetic="Cosmetic & Themed",mixed="Unclassified / Mixed"
    var description:String {switch self {
        case .vanilla:"Fixes and interface improvements without a stated overhaul."
        case .tactical:"New classes, systems or campaign mechanics."
        case .hardcore:"Collections explicitly advertised as harder."
        case .longWar:"Long War or LWOTC-based collections."
        case .cosmetic:"Themed or cosmetic intent; gameplay impact may vary."
        case .mixed:"Not enough creator metadata to assign an experience."
    }}
}
enum WorkshopDifficulty:String,Codable,Sendable {
    case harder="Advertised harder",unchanged="Advertised close to vanilla",unknown="Difficulty not stated"
}
struct WorkshopClassification {let experience:WorkshopExperience;let difficulty:WorkshopDifficulty;let evidence:String}
// Conservative metadata classification: explicit framework names or author claims,
// no inference of difficulty from popularity, broad Gameplay tags, or mod count.
func classifyWorkshop(title:String,description:String,tags:[String])->WorkshopClassification {
    let headline=title.lowercased(),body=String(description.prefix(4000)).lowercased()
    let combined=headline+"\n"+body
    func has(_ terms:[String],in value:String)->Bool{terms.contains{value.contains($0)}}
    let harder=has(["nightmare mode","hardcore challenge","make the game harder","making the game harder","increased difficulty","increase the difficulty","harder campaign","aims to send massive armies"],in:combined)
    let unchanged=has(["preserves the overall gameplay experience","not include any major content additions or gameplay changes","no balance changes","does not change gameplay","vanilla experience"],in:body)
    let difficulty:WorkshopDifficulty=harder ? .harder:unchanged ? .unchanged:.unknown
    if has(["lwotc","long war of the chosen","long war 2","long war collection"],in:headline) {return .init(experience:.longWar,difficulty:difficulty,evidence:"Long War framework named in title")}
    if harder {return .init(experience:.hardcore,difficulty:.harder,evidence:"Creator advertises increased challenge")}
    if has(["rpgo","amalgamation","supersoldier","tactical overhaul","gameplay overhaul","campaign overhaul"],in:headline) || has(["rpg overhaul mods","amalgamation plugins","tactical overhaul"],in:body) {return .init(experience:.tactical,difficulty:difficulty,evidence:"Named gameplay or class overhaul")}
    if (has(["quality of life","qol","bugfix","bug fix","vanilla+","vanilla plus"],in:headline) || (unchanged && has(["core collection","fixes","quality of life"],in:headline))) && !has(["overhaul","new enemies","new classes"],in:combined) {return .init(experience:.vanilla,difficulty:difficulty,evidence:"Fix / quality-of-life collection theme")}
    if has(["cosmetic","customization","customisation","voice pack","halo conversion","girls' frontline","girls’ frontline","소녀전선"],in:headline) {return .init(experience:.cosmetic,difficulty:difficulty,evidence:"Creator title identifies cosmetic or themed content")}
    let categoryTags=Set(tags.map{$0.lowercased()}).subtracting(["war of the chosen"])
    if !categoryTags.isEmpty,categoryTags.isSubset(of:["soldier customization","voice"]){return .init(experience:.cosmetic,difficulty:difficulty,evidence:"Only cosmetic or voice tags supplied")}
    return .init(experience:.mixed,difficulty:difficulty,evidence:"No specific experience stated")
}
struct WorkshopCollection:Sendable {
    let item:WorkshopItem
    let mods:[WorkshopItem]
    var fetched=Date()
    var name:String{String(item.title.prefix(120))}
}
struct WorkshopSuggestions:Codable,Sendable {
    let fetched:Date
    let items:[WorkshopItem]
}
func collectionID(_ raw:String)->String? {
    let trimmed=raw.trimmingCharacters(in:.whitespacesAndNewlines)
    if let id=safeWorkshopID(trimmed){return id}
    guard let url=URLComponents(string:trimmed),url.scheme?.lowercased()=="https",url.host?.lowercased()=="steamcommunity.com",url.user==nil,url.password==nil,url.port==nil,
          ["/sharedfiles/filedetails","/sharedfiles/filedetails/","/workshop/filedetails","/workshop/filedetails/"].contains(url.path),let ids=url.queryItems?.filter({$0.name=="id"}),ids.count==1 else{return nil}
    return safeWorkshopID(ids[0].value)
}
struct SteamCollectionChild:Decodable,Sendable {
    let publishedfileid:String;let sortorder:Int;let filetype:Int
}
struct SteamCollectionRow:Decodable,Sendable {
    let publishedfileid:String;let result:Int;let children:[SteamCollectionChild]?
}
private struct CollectionEnvelope:Decodable {struct Response:Decodable{let result:Int;let collectiondetails:[SteamCollectionRow]};let response:Response}
private struct PublishedEnvelope:Decodable {
    struct Tag:Decodable{let tag:String?}
    struct Row:Decodable{let publishedfileid:String;let result:Int;let title:String?;let consumer_app_id:Int?;let visibility:Int?;let description:String?;let tags:[Tag]?;let preview_url:String?}
    struct Response:Decodable{let publishedfiledetails:[Row]};let response:Response
}
// Ordering from the documented public Steam collection response; DFS preserves nested order.
func flattenWorkshopCollection(_ root:String,fetch:(String)async throws->SteamCollectionRow)async throws->[String] {
    var stack=Set<String>(),visited=Set<String>(),seen=Set<String>(),output=[String](),total=0
    func walk(_ id:String,_ depth:Int)async throws {
        guard depth<=8 else{try fail("Collection nesting exceeds eight levels.")}
        guard !stack.contains(id) else{try fail("Workshop collection contains a nested cycle.")}
        if visited.contains(id){return};guard visited.count<64 else{try fail("Collection contains too many nested collections.")}
        visited.insert(id);stack.insert(id);defer{stack.remove(id)}
        let row=try await fetch(id)
        guard row.result==1,row.publishedfileid==id,let children=row.children else{try fail("Collection is unavailable or is not public.")}
        let sorted=children.enumerated().sorted{a,b in a.element.sortorder==b.element.sortorder ? a.offset<b.offset:a.element.sortorder<b.element.sortorder}
        for (_,child) in sorted {
            total+=1;guard total<=5000,let childID=safeWorkshopID(child.publishedfileid) else{try fail("Invalid or oversized Workshop collection.")}
            if child.filetype==2 {try await walk(childID,depth+1)}
            else if child.filetype==0 {if seen.insert(childID).inserted{output.append(childID)}}
            else{try fail("Collection contains an unsupported Workshop item type.")}
        }
    }
    try await walk(root,0);guard !output.isEmpty else{try fail("Collection contains no mods.")};return output
}
func rankedCollectionIDs(_ html:String)throws->[String] {
    // Current official SSR cards contain two identical hrefs (image and title); preserve first order.
    guard html.contains("Most Popular (One Week)"),html.contains("Browsing: Collections") || html.contains("&quot;section&quot;:&quot;collections&quot;") || html.contains("\\\"section\\\":\\\"collections\\\"") else{try fail("Steam did not return the weekly collections listing.")}
    let regex=try NSRegularExpression(pattern:#"href="https://steamcommunity\.com/(?:sharedfiles|workshop)/filedetails/\?id=([0-9]{1,20})""#)
    var seen=Set<String>(),ids=[String]()
    for match in regex.matches(in:html,range:NSRange(html.startIndex...,in:html)) {
        if let range=Range(match.range(at:1),in:html),let id=safeWorkshopID(String(html[range])),seen.insert(id).inserted {ids.append(id)}
    }
    guard ids.count>=10 else{try fail("Steam's ranking page format changed or returned fewer than ten collections.")}
    return Array(ids.prefix(10))
}
struct SteamWorkshopClient {
    private func request(_ request:URLRequest,host:String)async throws->Data {
        let config=URLSessionConfiguration.ephemeral;config.httpShouldSetCookies=false;config.httpCookieStorage=nil;config.urlCredentialStorage=nil;config.timeoutIntervalForRequest=20;config.timeoutIntervalForResource=30
        let session=URLSession(configuration:config);defer{session.finishTasksAndInvalidate()}
        let (bytes,response)=try await session.bytes(for:request)
        guard let http=response as? HTTPURLResponse,http.statusCode==200,http.url?.scheme=="https",http.url?.host==host else{try fail("Steam Workshop is temporarily unavailable.")}
        var data=Data();for try await byte in bytes{guard data.count<4*1024*1024 else{try fail("Steam metadata response exceeds the safety limit.")};data.append(byte)}
        return data
    }
    private func api(_ method:String,countKey:String,ids:[String])async throws->Data {
        guard !ids.isEmpty,ids.count<=100,ids.allSatisfy({safeWorkshopID($0)==$0}) else{try fail("Invalid Workshop identifiers.")}
        var r=URLRequest(url:URL(string:"https://api.steampowered.com/ISteamRemoteStorage/"+method+"/v1/")!);r.httpMethod="POST";r.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        r.httpBody=Data(([countKey+"="+String(ids.count)]+ids.enumerated().map{"publishedfileids%5B"+String($0.offset)+"%5D="+$0.element}).joined(separator:"&").utf8)
        return try await request(r,host:"api.steampowered.com")
    }
    private func collections(_ ids:[String])async throws->[SteamCollectionRow] {
        let decoded=try JSONDecoder().decode(CollectionEnvelope.self,from:await api("GetCollectionDetails",countKey:"collectioncount",ids:ids))
        guard decoded.response.result==1 else{try fail("Steam collection lookup failed.")};return decoded.response.collectiondetails
    }
    private func metadata(_ ids:[String],includeDescription:Bool=true)async throws->[String:WorkshopItem] {
        var result=[String:WorkshopItem]()
        for start in stride(from:0,to:ids.count,by:100) {
            try Task.checkCancellation();let batch=Array(ids[start..<min(start+100,ids.count)])
            let decoded=try JSONDecoder().decode(PublishedEnvelope.self,from:await api("GetPublishedFileDetails",countKey:"itemcount",ids:batch))
            for row in decoded.response.publishedfiledetails where batch.contains(row.publishedfileid) {
                guard row.result==1,row.consumer_app_id==268500,row.visibility==0,let title=row.title,!title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{continue}
                let resultClass=classifyWorkshop(title:title,description:row.description ?? "",tags:row.tags?.compactMap(\.tag) ?? [])
                result[row.publishedfileid]=WorkshopItem(id:row.publishedfileid,title:String(title.prefix(300)),experience:resultClass.experience,difficulty:resultClass.difficulty,evidence:resultClass.evidence,preview:safeWorkshopPreviewURL(row.preview_url)?.absoluteString,description:includeDescription ? row.description.map{String($0.prefix(2500))}:nil)
            }
        }
        return result
    }
    func load(_ id:String)async throws->WorkshopCollection {
        guard let item=try await metadata([id])[id] else{try fail("This is not an available public XCOM 2 Workshop item.")}
        let mods=try await flattenWorkshopCollection(id){child in
            try Task.checkCancellation()
            guard try await metadata([child])[child] != nil,let row=try await collections([child]).first(where:{$0.publishedfileid==child}) else{try fail("A nested collection is not available for XCOM 2.")};return row
        }
        let records=try await metadata(mods,includeDescription:false)
        // Retain unavailable children by ID, but never claim they are installed or known titles.
        return WorkshopCollection(item:item,mods:mods.map{records[$0] ?? WorkshopItem(id:$0,title:"Unavailable Workshop item "+$0)})
    }
    func suggested()async throws->WorkshopSuggestions {
        var r=URLRequest(url:URL(string:"https://steamcommunity.com/workshop/browse/?appid=268500&section=collections&browsesort=trend&actualsort=trend&days=7&l=english")!);r.setValue("en",forHTTPHeaderField:"Accept-Language")
        let data=try await request(r,host:"steamcommunity.com");guard let html=String(data:data,encoding:.utf8) else{try fail("Steam ranking page encoding was not recognised.")}
        let ids=try rankedCollectionIDs(html),records=try await metadata(ids),rows=try await collections(ids)
        guard records.count==10,ids.allSatisfy({id in rows.contains{$0.publishedfileid==id && $0.result==1 && $0.children != nil}}) else{try fail("Steam's ten listed collections could not all be verified.")}
        return WorkshopSuggestions(fetched:Date(),items:ids.compactMap{records[$0]})
    }
}
