import AppKit
let size=NSSize(width:1024,height:1024)
let icon=NSImage(size:size)
icon.lockFocus()
let path=NSBezierPath(roundedRect:NSRect(x:92,y:92,width:840,height:840),xRadius:193,yRadius:193)
NSGradient(starting:NSColor(srgbRed:0.07,green:0.49,blue:0.4,alpha:1),ending:NSColor(srgbRed:0.015,green:0.14,blue:0.19,alpha:1))!.draw(in:path,angle:-76)
let leaf=NSImage(systemSymbolName:"leaf.fill",accessibilityDescription:nil)!.withSymbolConfiguration(.init(paletteColors:[NSColor(srgbRed:0.74,green:1,blue:0.68,alpha:1)]))!
let w:CGFloat=570,h=w*leaf.size.height/leaf.size.width
leaf.draw(in:NSRect(x:512-w/2,y:512-h/2,width:w,height:h))
icon.unlockFocus()
let data=NSBitmapImageRep(data:icon.tiffRepresentation!)!.representation(using:.png,properties:[:])!
try data.write(to:URL(fileURLWithPath:"work/icon.png"))
