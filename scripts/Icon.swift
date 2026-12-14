// Render the 02A artwork at every macOS icon size. Coordinates run top to bottom.
import AppKit

func color(_ n: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(n >> 16)/255, green: CGFloat(n >> 8 & 255)/255,
            blue: CGFloat(n & 255)/255, alpha: alpha)
}
func render(_ size: Int) throws -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = NSGraphicsContext.current!.cgContext
    let scale = CGFloat(size) / 1024
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: scale, y: -scale)
    ctx.translateBy(x: 100, y: 100)
    ctx.scaleBy(x: 824/350, y: 824/350)
    func glow(_ center: CGPoint, _ radius: CGFloat, _ tint: Int, _ alpha: CGFloat) {
        NSGradient(starting: color(tint, alpha), ending: color(tint, 0))!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
    let tile = NSBezierPath()
    tile.move(to: .init(x: 175, y: 0))
    for i in 0..<4 {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            switch i {
            case 0: return .init(x: x, y: y)
            case 1: return .init(x: 350-y, y: x)
            case 2: return .init(x: 350-x, y: 350-y)
            default: return .init(x: y, y: 350-x)
            }
        }
        tile.line(to: p(234,0))
        tile.curve(to: p(350,116), controlPoint1: p(320,0), controlPoint2: p(350,30))
        tile.line(to: p(350,175))
    }
    tile.close()
    ctx.saveGState()
    ctx.setShadow(offset: .init(width: 0,height: 14*scale), blur: 25*scale,
                  color: color(0x071328,0.32).cgColor)
    color(0x031744).setFill()
    tile.fill()
    ctx.restoreGState()
    ctx.saveGState()
    tile.addClip()
    NSGradient(colors: [color(0x072f7b),color(0x021747),color(0x001352)])!
        .draw(from: .zero, to: .init(x: 110,y: 350), options: [.drawsAfterEndingLocation])
    glow(.init(x: 40,y: 0), 220, 0x004fe8, 0.45)
    glow(.init(x: 290,y: 310), 190, 0x1133ba, 0.30)
    for (width, opacity) in [(15.0,0.08),(7.0,0.2),(3.0,0.55)] {
        tile.lineWidth = width
        color(0x628bff,opacity).setStroke()
        tile.stroke()
    }
    ctx.restoreGState()
    for right in [false,true] {
        ctx.saveGState()
        if right { ctx.translateBy(x:350,y:0); ctx.scaleBy(x:-1,y:1) }
        let wing = NSBezierPath()
        wing.move(to: .init(x:27,y:99))
        wing.curve(to: .init(x:66,y:75), controlPoint1:.init(x:27,y:69), controlPoint2:.init(x:44,y:62))
        wing.line(to: .init(x:149,y:125))
        wing.curve(to: .init(x:170,y:165), controlPoint1:.init(x:166,y:135), controlPoint2:.init(x:170,y:145))
        wing.line(to: .init(x:170,y:270))
        wing.curve(to: .init(x:144,y:284), controlPoint1:.init(x:170,y:288), controlPoint2:.init(x:162,y:293))
        wing.line(to: .init(x:49,y:236))
        wing.curve(to: .init(x:27,y:197), controlPoint1:.init(x:32,y:228), controlPoint2:.init(x:27,y:217))
        wing.close()
        ctx.saveGState()
        ctx.setShadow(offset: .init(width: 0,height: 14*scale),blur: 33*scale,color:color(0x000022,0.6).cgColor)
        color(0x02215d).setFill()
        wing.fill()
        ctx.restoreGState()
        wing.addClip()
        let base = right ? [0xf4c2ff,0xc187ff,0x805ff0,0x5788ff] : [0x66faff,0x00c8f1,0x008fea,0x42a1ff]
        NSGradient(colors:base.map{ color($0) })!.draw(from:.init(x:30,y:70),to:.init(x:172,y:282),options:[.drawsAfterEndingLocation,.drawsBeforeStartingLocation])
        glow(.init(x:40,y:215),128,right ? 0xffc1ff : 0x00faff,0.44)
        glow(.init(x:158,y:139),70,0xffffff,0.23)
        glow(.init(x:155,y:288),60,0xceeeff,0.63)
        for step in (1...42).reversed() {
            let width = CGFloat(step)
            let opacity = 0.055 * exp(-width/12) + 0.55 * exp(-width/3) + (step <= 3 ? 0.36 : 0)
            wing.lineWidth = width
            color(0xffffff,opacity).setStroke()
            wing.stroke()
        }
        ctx.restoreGState()
    }
    return rep.representation(using:.png,properties:[:])!
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let file = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
        try render(size*scale).write(to: folder.appendingPathComponent(file))
    }
}
