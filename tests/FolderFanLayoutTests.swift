import Foundation
import CoreGraphics

@main struct FolderFanLayoutTests {
    static func main() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let anchors = [CGRect(x: 680,y: 10,width: 64,height: 64), CGRect(x: 0,y: 400,width: 64,height: 64), CGRect(x: 1376,y: 400,width: 64,height: 64)]
        for edge in [FolderFanEdge.bottom,.left,.right] {
            for count in [0,1,10,11,500] {
                let anchor = anchors[edge == .bottom ? 0 : edge == .left ? 1 : 2]
                let layout = FolderFanLayout(anchor: anchor, screen: screen, requestedIconSize: 56, itemCount: count, edge: edge)
                precondition(screen.contains(layout.frame), "The entire fan must fit the actual screen")
                precondition(layout.slotCount <= 10 && layout.slotCount >= 1)
                precondition(layout.visibleItemCount <= count)
                precondition(!layout.hasMore || layout.visibleItemCount < count)
                for index in 0..<layout.slotCount {
                    precondition(layout.backgroundZIndex < layout.itemZIndex(at: index), "The close background must never intercept a visible item or View All")
                    precondition(CGRect(origin: .zero, size: layout.frame.size).contains(layout.rowFrame(at: index)))
                }
                if count > 10 { precondition(layout.hasMore) }
                if layout.slotCount > 2 {
                    precondition(layout.iconCenters.first!.x != layout.iconCenters.last!.x, "A fan must sweep sideways, not form a straight column")
                    precondition(layout.rotations.last != 0)
                }
            }
        }
        for x in [0.0,1376.0] {
            let layout=FolderFanLayout(anchor:CGRect(x:x,y:10,width:64,height:64),screen:screen,requestedIconSize:140,itemCount:500,edge:.bottom)
            precondition(screen.contains(layout.frame))
            precondition(layout.hasMore)
        }
        let secondary=CGRect(x:-1920,y:-200,width:1920,height:1080)
        let shifted=FolderFanLayout(anchor:CGRect(x:-900,y:-190,width:64,height:64),screen:secondary,requestedIconSize:90,itemCount:500,edge:.bottom)
        precondition(secondary.contains(shifted.frame))
        let compact=FolderFanLayout(anchor:CGRect(x:0,y:0,width:32,height:32),screen:CGRect(x:0,y:0,width:300,height:200),requestedIconSize:140,itemCount:500,edge:.left)
        precondition(CGRect(x:0,y:0,width:300,height:200).contains(compact.frame))
        print("PASS: 0/1/10/11/500 items; three dock edges, real curve, explicit overflow and screen bounds")
    }
}
