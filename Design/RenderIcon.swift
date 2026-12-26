// Build from this directory on macOS with swift RenderIcon.swift.
// All artwork is drawn as Bézier paths in a 1024 pt space.
import Foundation
import CoreGraphics
import ImageIO

typealias F = CGFloat
typealias Stops = [(F,UInt32,F)]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func p(_ x:F,_ y:F) -> CGPoint { CGPoint(x:x,y:y) }
func rgb(_ v:UInt32,_ alpha:F=1) -> CGColor {
    CGColor(colorSpace:space,components:[F(v>>16)/255,F(v>>8&255)/255,F(v&255)/255,alpha])!
}
func palette(_ stops:Stops) -> CGGradient {
    CGGradient(colorsSpace:space,colors:stops.map{rgb($0.1,$0.2)} as CFArray, locations:stops.map{$0.0})!
}
func path(_ pts:[F]...) -> CGPath {
    let curve=CGMutablePath()
    for (i,s) in pts.enumerated(){
        if i==0 { curve.move(to:p(s[0],s[1])); continue }
        switch s.count {
        case 6: curve.addCurve(to:p(s[4],s[5]),control1:p(s[0],s[1]),control2:p(s[2],s[3]))
        case 4: curve.addQuadCurve(to:p(s[2],s[3]),control:p(s[0],s[1]))
        default:curve.addLine(to:p(s[0],s[1]))
        }
    }
    curve.closeSubpath()
    return curve
}
func box(_ x:F,_ y:F,_ w:F,_ h:F,_ r:F) -> CGPath {
    CGPath(roundedRect:CGRect(x:x,y:y,width:w,height:h),cornerWidth:r,cornerHeight:r,transform:nil)
}
func disk(_ x:F,_ y:F,_ r:F) -> CGPath {
    CGPath(ellipseIn:CGRect(x:x-r,y:y-r,width:r*2,height:r*2),transform:nil)
}
extension CGContext {
    func within(_ shape:CGPath?=nil,_ body:()->Void){
        saveGState()
        if let shape {addPath(shape);clip()}
        body()
        restoreGState()
    }
    func line(_ a:CGPoint,_ b:CGPoint,_ stops:Stops,scope:CGPath?=nil){
        within(scope){
            drawLinearGradient(palette(stops),start:a,end:b,options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
    }
    func glow(_ pt:CGPoint,_ radius:F,_ stops:Stops){
        drawRadialGradient(palette(stops),startCenter:pt,startRadius:0,endCenter:pt,endRadius:radius,options:[])
    }
    func paint(_ shape:CGPath,_ color:CGColor){
        setFillColor(color);addPath(shape);fillPath()
    }
    func outline(_ shape:CGPath,_ w:F,_ color:CGColor) {
        setLineWidth(w);setStrokeColor(color);addPath(shape);strokePath()
    }
    func cast(_ shape:CGPath,_ x:F,_ y:F,_ spread:F,_ colour:CGColor){
        // Core Graphics shadows use pixels measured in unflipped bitmap space.
        within {
            let scale=hypot(ctm.a,ctm.b); let v=CGSize(width:x*scale,height:-y*scale)
            setShadow(offset:v,blur:spread*scale,color:colour)
            paint(shape,rgb(0xFFFFFF))
        }
    }
}
enum Format { case icon, night, emblem }
func draw(_ c:CGContext,format:Format) {
    let dark = format == .night
    if dark {
        c.line(p(178,0),p(842,1034),[(0,0x211F49,1),(0.5,0x1B1745,1),(1,0x11112C,1)])
        c.glow(p(50,280),730,[(0,0x3A86FF,0.42),(1,0x355AF7,0)])
        c.glow(p(901,853),603,[(0,0x673AFE,0.58),(1,0x4437AA,0)])
    } else if format == .icon {
        c.line(p(178,0),p(842,1034),[(0,0x5979FF,1),(0.37,0x4156EC,1),(0.8,0x4634CD,1),(1,0x3622AF,1)])
        c.glow(p(1085,16),854,[(0,0xAF8AFF,0.96),(0.6,0x8858FF,0.52),(1,0x7046FA,0)])
        c.glow(p(-41,734),736,[(0,0x229DFF,0.65),(1,0x4051FC,0)])
        c.glow(p(651,1115),582,[(0,0x8531FF,0.67),(1,0x6E27FE,0)])
        c.glow(p(122,-88),550,[(0,0x9FE6FF,0.55),(1,0x7FCCFF,0)])
    }
    c.translateBy(x:520,y:505)
    c.rotate(by:-0.17)
    if format == .emblem { c.scaleBy(x:1.15,y:1.15) }
    c.translateBy(x:-512,y:-512)
    let paper = path([283,174],[741,174],[820,174,866,220,866,299],
                     [866,543],[866,591,854,622,826,653],
                     [676,809],[642,843,613,858,560,858],
                     [283,858],[204,858,158,812,158,733],
                     [158,299],[158,220,204,174,283,174])
    let photo = box(204,220,616,584,81)
    let flap = path([866,543],[866,591,854,622,826,653],[676,809],
                    [642,843,613,858,560,858],
                    [614,858,624,803,613,735],
                    [599,647,627,604,713,607],
                    [796,610,866,614,866,543])
    if format != .emblem {
        c.cast(paper,5,39,68,rgb(0x170862,0.49))
        c.cast(paper,2,14,23,rgb(0x170A67,0.26))
    } else {
        c.cast(paper,-2,18,30,rgb(0x25136D,0.27))
        c.outline(paper,7,rgb(0x5541C6,0.35))
    }
    c.within{
        c.translateBy(x:-0.9,y:6)
        c.paint(paper,rgb(0xBECBFF))
    }
    c.line(p(410,180),p(632,876),dark ? [(0,0xEEF4FF,1),(0.6,0xCBD9FF,1),(1,0xBABFFF,1)] : [(0,0xFFFFFF,1),(0.54,0xFBFDFF,1),(1,0xE2E9FF,1)],scope:paper)
    c.within(paper){
        c.outline(paper,6,rgb(0xFFFFFF,0.76))
        c.within(photo){
            if dark {
                c.line(p(390,191),p(480,600),[(0,0x244BCA,1),(0.53,0x6564EA,1),(1,0xFFB7A2,1)])
                c.glow(p(645,477),295,[(0,0xFF9948,0.78),(0.6,0xFF7CAA,0.33),(1,0xFC97EF,0)])
            } else {
                c.line(p(390,191),p(480,600),[(0,0x77ACFF,1),(0.62,0xD5EAFF,1),(1,0xFFF0DB,1)])
                c.glow(p(690,432),304,[(0,0xFFFFF3,1),(0.5,0xFFF0DB,0.86),(1,0xFFF1E7,0)])
            }
            c.line(p(615,271),p(665,468),dark ? [(0,0xFF8642,1),(1,0xFFE599,1)] : [(0,0xFF6444,1),(0.5,0xFF963A,1),(1,0xFFCF45,1)],scope:disk(625,375,93))
            let far = path([144,726],[367,675,500,531,653,490],[735,468,806,483,857,435],[901,922],[132,903])
            c.line(p(566,443),p(601,686),[(0,0x8752FF,1),(0.58,0xA890FF,1),(1,0xB2CCFF,1)],scope:far)
            let ridge = path([148,464],[237,395,324,390,423,490],[481,549,530,607,745,655],[879,720],[889,931],[116,890])
            c.line(p(250,428),p(518,733),dark ? [(0,0x528DFF,1),(0.57,0x2F5DEC,1),(1,0x523AD6,1)] : [(0,0x497DFF,1),(0.57,0x3556EF,1),(1,0x4C38E9,1)],scope:ridge)
            let near = path([160,702],[300,719,422,660,515,595],[613,526,728,515,873,595],[874,891],[130,874])
            c.line(p(280,572),p(627,795),dark ? [(0,0x764DFF,1),(0.50,0x4823BC,1),(1,0x192189,1)] : [(0,0x7842FF,1),(0.50,0x542BDF,1),(1,0x2623B7,1)],scope:near)
            c.outline(photo,3,rgb(0x576ADF,0.10))
        }
        c.glow(p(708,672),261,[(0,0x160487,0.26),(1,0x3B2791,0)])
        c.cast(flap,-17,13,56,rgb(0x16064C,0.48))
        c.cast(flap,-4,2,12,rgb(0x130958,0.14))
        c.line(p(621,609),p(743,746),[(0,0xFDFEFF,1),(0.2,0xFFFFFF,1),(0.59,0xE5EAFF,1),(0.91,0xA1B4F7,1),(1,0x7E94EE,1)],scope:flap)
        c.within(flap) {
            c.glow(p(638,635),162,[(0,0xFFFFFF,0.9),(1,0xFFFFFF,0)])
            c.outline(flap,4,rgb(0xFFFFFF,0.57))
        }
    }
}

func file(_ name:String,_ format:Format,_ size:Int) {
    let bitmap: CGImageAlphaInfo = format != .emblem ? .noneSkipLast : .premultipliedLast
    let ctx=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:bitmap.rawValue)!
    ctx.translateBy(x:0,y:F(size))
    ctx.scaleBy(x:F(size)/1024,y:-F(size)/1024)
    draw(ctx,format:format)
    let out=URL(fileURLWithPath:name)
    let dest=CGImageDestinationCreateWithURL(out as CFURL,"public.png" as CFString,1,nil)!
    CGImageDestinationAddImage(dest,ctx.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(dest))
}
file("AppIcon.png",.icon,1024)
file("Emblem.png",.emblem,512)
file("look.png",.icon,320)
file("small.png",.icon,40)
file("tiny.png",.emblem,28)

file("AppIconDark.png",.night,1024)
file("night-look.png",.night,320)
