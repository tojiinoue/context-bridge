import Foundation

actor EventCounter { var count=0; func receive(_ event: MeetEvent) -> Bool { count += 1; return event.joined }; func value()->Int {count} }
@main struct MeetServerTests {
    static func main() async throws {
        let token=String(repeating:"b",count:64), server=MeetServer(token: String(repeating:"b",count:64), port:0), counter=EventCounter()
        server.onEvent={ event in await counter.receive(event) }
        let port: UInt16 = await withCheckedContinuation { c in server.onStatus={ _, port in if let port { c.resume(returning:port) } }; server.start() }
        let event=MeetEvent(version:1,session:UUID().uuidString,meetingCode:"abc-defg-hij",sequence:1,joined:true,sharing:"unknown",sentAt:Date().timeIntervalSince1970,image:nil)
        var request=URLRequest(url:URL(string:"http://127.0.0.1:\(port)/v1/meet")!); request.httpMethod="POST";request.httpBody=try JSONEncoder().encode(event);request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        let (body,response)=try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode==200, String(data:body,encoding:.utf8)?.contains("\"captureImages\":true")==true else { throw bridgeError("loopbackのMeet通知失敗") }
        request.setValue("Bearer wrong",forHTTPHeaderField:"Authorization")
        let (_,bad)=try await URLSession.shared.data(for:request)
        guard (bad as? HTTPURLResponse)?.statusCode==400, await counter.value()==1 else {throw bridgeError("未認証の通知がアプリに到達")}
        request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization");request.setValue("https://evil.example",forHTTPHeaderField:"Origin")
        let (_,origin)=try await URLSession.shared.data(for:request)
        guard (origin as? HTTPURLResponse)?.statusCode==400, await counter.value()==1 else {throw bridgeError("Webサイトからの通知を許可")}
        server.stop()
        print("PASS: 実loopback HTTP、正規通知の応答、トークン不一致/不正Originをアプリ到達前に拒否")
    }
}
