import Foundation
import CoreGraphics

@main struct PanelTest {
    static func main() {
        let compact = PanelGeometry.top + CGFloat(PanelGeometry.compactRows) * PanelGeometry.rowHeight + PanelGeometry.bottom
        let expanded = PanelGeometry.top + CGFloat(PanelGeometry.maxRows) * PanelGeometry.rowHeight + PanelGeometry.bottom
        precondition(PanelGeometry.compactRows==3 && PanelGeometry.maxRows==9)
        precondition(compact==139 && expanded==337 && PanelGeometry.width==306)
        for origin in [CGPoint.zero, CGPoint(x:-1600,y:-300), CGPoint(x:1200,y:640)] {
            let screen = CGRect(origin:origin,size:CGSize(width:1440,height:875))
            let anchor = CGRect(x:screen.maxX-355,y:screen.maxY+2,width:24,height:23)
            let icon = CGPoint(x:anchor.midX,y:anchor.midY)
            precondition(!PanelGeometry.shouldDismiss(at:icon,primary:true,button:anchor))
            precondition(PanelGeometry.shouldDismiss(at:icon,primary:false,button:anchor))
            precondition(PanelGeometry.shouldDismiss(at:icon,primary:true,button:nil))
            precondition(PanelGeometry.shouldDismiss(at:CGPoint(x:anchor.maxX+1,y:anchor.midY),primary:true,button:anchor))
            let normal = PanelGeometry.frame(in:screen,button:anchor,height:compact)
            precondition(normal.size == CGSize(width:306,height:139))
            precondition(normal.midX == anchor.midX && normal.maxY == screen.maxY - 5)
            // All intermediate frames must grow down from the same point.
            for step in 0...12 {
                let h = compact + (expanded - compact) * CGFloat(step) / 12
                let frame = PanelGeometry.frame(in:screen,button:anchor,height:h)
                precondition(frame.midX == normal.midX && frame.maxY == normal.maxY)
                precondition(frame.height == h && screen.contains(frame))
            }
            for delta:CGFloat in [-1050,339] {
                let edge = PanelGeometry.frame(in:screen,button:anchor.offsetBy(dx:delta,dy:0),height:expanded)
                precondition(screen.contains(edge) && edge.maxY == normal.maxY)
                precondition(delta < 0 ? edge.minX == screen.minX + 6 : edge.maxX == screen.maxX - 6)
            }
            let dragged = normal.offsetBy(dx:-100,dy:-50)
            let detached = PanelGeometry.frame(in:screen,button:anchor,detached:dragged,height:expanded)
            precondition(detached.minX == dragged.minX && detached.maxY == dragged.maxY)
            precondition(PanelGeometry.frame(in:screen,button:nil,height:compact).midX == screen.midX)
        }
        print("PASS · Simge ve dış tıklamalar, üç ve dokuz satır, sabit üst kenar, üç ekran ve sürükleme")
    }
}
