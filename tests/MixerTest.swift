import Foundation

@main struct MixerCheck {
    static func main() {
        let state = Mixer()
        state.systemShown = false
        func packet(_ ids:[Int], first:Bool = true, last:Bool = true, active:Int = 1, events:Bool = false) {
            let channels = ids.map { i -> [String:Any] in
                ["id":i,"origin":"https://example.org","title":"Tab \(i)","mode":"media","win":1,"index":i,
                 "active":i==active,"audible":i==1,"empty":false,"changed":false,"group":false,"from":false,
                 "volume":100,"balance":0,"muted":false]
            }
            let packet:[String:Any]=["type":"tabs","first":first,"last":last,"entries":channels,"solo":0,"activationEvents":events]
            state.receive(try! JSONSerialization.data(withJSONObject:packet))
        }

        var hides = 0, shows = 0
        state.onHide = { hides += 1 }
        state.onShow = { shows += 1 }
        packet(Array(1...100),last:false)
        precondition(state.tabs.isEmpty)
        packet(Array(101...156),first:false)
        precondition(state.tabs.count==156 && state.visible.count==156)
        precondition(!state.expanded && state.displayed.map(\.id)==[1,2,3] && state.height==139)

        // The scroll view receives all rows. Only the window height is capped.
        state.toggleExpanded()
        precondition(state.expanded && state.displayed.map(\.id)==Array(1...156))
        precondition(state.height==337)
        state.selected=155
        precondition(state.height==337)
        state.toggleExpanded()
        precondition(!state.expanded && state.selected==nil && state.height==139)

        // Search includes tabs outside the compact list, even before expansion.
        state.searching=true
        state.query="Tab 15"
        precondition(state.displayed.map(\.id)==[15,150,151,152,153,154,155,156])
        precondition(state.height==304)
        state.query="Tab 155"
        precondition(state.displayed.map(\.id)==[155] && state.height==73)
        state.query="no such title"
        precondition(state.displayed.isEmpty && state.height==73)
        state.reopen()
        precondition(!state.searching && state.query.isEmpty && state.displayed.map(\.id)==[1,2,3])
        state.toggleExpanded()
        state.selected=100
        state.reopen()
        precondition(!state.expanded && state.selected==nil && state.height==139)

        let name=state.name(for:state.tabs[5])
        packet([6,3,4,2,1,5,7])
        precondition(state.displayed.map(\.id)==[6,3,4] && state.name(for:state.tabs[0])==name)
        state.selected=6
        precondition(state.height==139)
        packet([2,3,4,6,1,5,7])
        precondition(state.selected==nil && state.displayed.map(\.id)==[2,3,4])
        state.toggleExpanded()
        precondition(state.displayed.count==7 && state.height==271)
        state.selected=6
        packet([2,3,4,1,5,7])
        precondition(state.selected==nil && state.displayed.count==6 && state.height==238)
        state.reopen()
        state.all=false
        precondition(state.visible.map(\.id)==[1] && state.height==73)
        state.all=true
        packet(Array(1...156))
        state.toggleFavorite(state.tabs[25])
        precondition(state.visible.first?.id==26 && state.displayed.map(\.id)==[26,1,2])
        let first=state.tabs[0],second=state.tabs[1]
        state.level(first,59)
        state.level(first,60)
        state.level(second,25)
        precondition(state.tabs[0].volume==60 && state.tabs[1].volume==25)
        state.level(first,0)
        precondition(state.tabs[0].muted && state.tabs[0].volume==60 && !state.tabs[1].muted)
        state.selected=26
        packet([1,2])
        precondition(state.favorites.isEmpty && state.selected==nil)
        precondition(state.displayed.map(\.id)==[1,2] && state.height==106)
        precondition(hides==0)
        packet([2],last:false,active:2)
        precondition(hides==0)
        packet([1],first:false,active:2)
        precondition(hides==1)
        packet([2,3,1],active:2)
        precondition(hides==1)
        packet([2,3,1],active:0)
        precondition(hides==2)
        state.receive(Data(#"{"type":"show","id":3}"#.utf8))
        packet([3,2,1],active:3)
        precondition(hides==2 && shows==1)
        state.level(state.tabs[0],42)
        state.receive(Data(#"{"type":"hide"}"#.utf8))
        precondition(hides==3 && state.tabs[0].volume==42)
        state.receive(Data(#"{"type":"show","id":2}"#.utf8))
        packet([2,3,1],active:2,events:true)
        packet([],events:true)
        precondition(hides==3 && shows==2)
        precondition(state.displayed.isEmpty && state.height==73)
        // Bridge migration carries only settings under a one-way page key.
        func legacy(_ id:Int,_ volume:Int,group:Bool = false) -> Channel {
            Channel(id:id,title:"Lecture",origin:"https://player.test",mode:"media",win:1,index:id,
                    active:false,audible:false,empty:false,changed:true,group:group,from:false,
                    volume:volume,balance:0,muted:true)
        }
        let migration = Mixer.migration([legacy(1,26)])!
        let raw = String(decoding:migration,as:UTF8.self)
        precondition(!raw.contains("Lecture") && !raw.contains("player.test"))
        precondition(raw.contains("4e24c4812d7631385c222bf9efa1fcb985871322cc5d22b4426a84b0022f4aaf") && raw.contains(#""muted":true"#))
        precondition(Mixer.migration([legacy(1,100,group:true)]) == nil)
        precondition(Mixer.migration([legacy(1,20),legacy(2,50)]) == nil)
        precondition(String(decoding:Mixer.migration([legacy(1,26,group:true)])!,as:UTF8.self).contains(#""muted":false"#))
        state.shutdown()
        print("PASS · Özel başlıklar saklanmadan ses ayarlarının aktarımı")
        print("PASS · 156 sekme, genişletme, arama, satır içi düzenleme, sabitleme ve bağımsız ses düzeyleri")
    }
}
