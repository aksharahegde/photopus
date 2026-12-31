import CoreImage
import CoreML
import Vision
import Metal
import Foundation
let P3=CGColorSpace(name:CGColorSpace.extendedLinearDisplayP3)!, sRGB=CGColorSpace(name:CGColorSpace.sRGB)!
let dev=MTLCreateSystemDefaultDevice()!, q=dev.makeCommandQueue()!
let ctx=CIContext(mtlCommandQueue:q,options:[.workingFormat:CIFormat.RGBAh,.workingColorSpace:P3,.cacheIntermediates:false])
let clock=ContinuousClock(); func ms(_ d:Duration)->Double{Double(d.components.seconds)*1000+Double(d.components.attoseconds)/1e15}
let src="""
#include <CoreImage/CoreImage.h>
using namespace metal;
[[stitchable]] float4 cocMap(coreimage::sample_t d, float focus, float zone, float fall){ float c=saturate((abs(d.r-focus)-zone)/fall); return float4(c,c,c,1); }
[[stitchable]] float4 divide(coreimage::sample_t a, coreimage::sample_t w, coreimage::sample_t orig, coreimage::sample_t hole){ float v=w.r>1e-3? a.r/w.r : orig.r; v=mix(orig.r,v,saturate(hole.r)); return float4(v,v,v,1); }
[[stitchable]] float4 mul1m(coreimage::sample_t a, coreimage::sample_t m){ float w=1-saturate(m.r); return float4(a.rgb*w,1); }
[[stitchable]] float4 compose(coreimage::sample_t sharp, coreimage::sample_t blur, coreimage::sample_t coc, coreimage::sample_t mask, float R){ float s=1-smoothstep(0.5,2.5,coc.r*R); s=max(s,saturate(mask.r)); return float4(mix(blur.rgb,sharp.rgb,s),1); }
// Gather background only: a neighbour counts if its own blur disc reaches this pixel and it is not subject.
[[stitchable]] float4 gather(coreimage::sampler img, coreimage::sampler coc, coreimage::sampler mask, float R, float taps, float boost, coreimage::destination dest){
  float2 p=dest.coord(); float rc=coc.sample(coc.transform(p)).r*R; float3 sum=0; float wsum=0;
  float r0=max(rc,1.0);
  for(int i=0;i<int(taps);i++){ float t=(float(i)+0.5)/taps; float r=sqrt(t)*r0; float a=2.39996323*float(i); float2 o=p+r*float2(cos(a),sin(a));
    float3 c=img.sample(img.transform(o)).rgb; float cj=coc.sample(coc.transform(o)).r*R; float m=saturate(mask.sample(mask.transform(o)).r);
    float w=saturate(cj-r+1.0)*(1-m)*(1-m)+1e-4*(1-m); float l=max(c.r,max(c.g,c.b)); w*=1+boost*l*l; sum+=c*w; wsum+=w; }
  return float4(wsum>1e-5? sum/wsum : img.sample(img.transform(p)).rgb,1); }
"""
let ks=Dictionary(uniqueKeysWithValues:try CIKernel.kernels(withMetalString:src).map{($0.name,$0)})
func col(_ n:String,_ e:CGRect,_ a:[Any])->CIImage{(ks[n] as! CIColorKernel).apply(extent:e,arguments:a)!}
extension CIImage{ func fit(_ e:CGRect)->CIImage{transformed(by:.init(translationX:-extent.minX,y:-extent.minY)).transformed(by:.init(scaleX:e.width/extent.width,y:e.height/extent.height)).cropped(to:e)}
 func f(_ n:String,_ p:[String:Any])->CIImage{applyingFilter(n,parameters:p)}
 func blur(_ s:Double)->CIImage{clampedToExtent().applyingGaussianBlur(sigma:s).cropped(to:extent)}
 func bake()->CIImage{ let e=extent; let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:Int(e.width),height:Int(e.height),mipmapped:false); d.usage=[.shaderRead,.shaderWrite]; let t=dev.makeTexture(descriptor:d)!; ctx.render(self,to:t,commandBuffer:nil,bounds:e,colorSpace:P3); return CIImage(mtlTexture:t,options:[.colorSpace:P3])! }
 func save(_ p:String){try! ctx.writeJPEGRepresentation(of:self,to:URL(fileURLWithPath:p),colorSpace:sRGB,options:[kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption:0.92])} }
func guided(_ low:CIImage,_ g:CIImage)->CIImage{ let f=CIFilter(name:"CIGuidedFilter")!; f.setValue(low,forKey:"inputImage"); f.setValue(g,forKey:"inputGuideImage"); f.setValue(4,forKey:"inputRadius"); f.setValue(0.001,forKey:"inputEpsilon"); return f.outputImage!.f("CIColorClamp",["inputMinComponents":CIVector(x:0,y:0,z:0,w:0)]).cropped(to:f.outputImage!.extent).fit(g.extent)}
func mm(_ i:CIImage,_ n:String,_ r:Double)->CIImage{i.clampedToExtent().f(n,["inputRadius":r]).cropped(to:i.extent)}
func locked(_ low:CIImage,_ g:CIImage)->CIImage{ guided(low,g).f("CIMinimumCompositing",[kCIInputBackgroundImageKey:mm(low,"CIMorphologyMaximum",6).blur(1).fit(g.extent)]).f("CIMaximumCompositing",[kCIInputBackgroundImageKey:mm(low,"CIMorphologyMinimum",6).blur(1).fit(g.extent)]).cropped(to:g.extent)}
let extra:[String:CIKernel]={ let s="""
#include <CoreImage/CoreImage.h>
using namespace metal;
[[stitchable]] float4 div3(coreimage::sample_t n, coreimage::sample_t d){ return float4(n.rgb/max(d.r,1e-4),1); }
[[stitchable]] float4 over(coreimage::sample_t b, coreimage::sample_t f, coreimage::sample_t m, coreimage::sample_t c){ return float4(mix(b.rgb,f.rgb,saturate(m.r)*smoothstep(0.02,0.3,c.r)),1); }
"""; return Dictionary(uniqueKeysWithValues:try! CIKernel.kernels(withMetalString:s).map{($0.name,$0)}) }()
setbuf(stdout,nil)
let cfg=MLModelConfiguration(); cfg.computeUnits = .all
var model:MLModel!; let tl=try clock.measure{ model=try MLModel(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]),configuration:cfg) }
let ind=model.modelDescription.inputDescriptionsByName.first!, c0=ind.value.imageConstraint!; print("model load",Int(ms(tl)),"ms input",ind.key,c0.pixelsWide,"x",c0.pixelsHigh,"output",model.modelDescription.outputDescriptionsByName.keys)
func grey(_ i:CIImage)->CIImage{i.f("CIColorMatrix",["inputGVector":CIVector(x:1,y:0,z:0,w:0),"inputBVector":CIVector(x:1,y:0,z:0,w:0),"inputAVector":CIVector(x:0,y:0,z:0,w:0),"inputBiasVector":CIVector(x:0,y:0,z:0,w:1)]).cropped(to:i.extent)}
func px(_ i:CIImage,_ x:Double,_ y:Double)->Float{var p=[Float](repeating:0,count:4);ctx.render(i,toBitmap:&p,rowBytes:16,bounds:.init(x:i.extent.minX+floor(x*i.extent.width),y:i.extent.minY+floor(y*i.extent.height),width:1,height:1),format:.RGBAf,colorSpace:P3);return p[0]}
// args: name path focusX focusY(top-origin)
var a=Array(CommandLine.arguments.dropFirst(2))
while a.count>=4 { let name=a[0], full=CIImage(contentsOf:URL(fileURLWithPath:a[1]),options:[.applyOrientationProperty:true])!, fx=Double(a[2])!, fy=1-Double(a[3])!; a.removeFirst(4)
 let k=(ProcessInfo.processInfo.environment["FULL"] != nil ? 4096.0 : 2560.0)/max(full.extent.width,full.extent.height); let e=CGRect(x:0,y:0,width:floor(full.extent.width*k),height:floor(full.extent.height*k))
 let img=full.f("CILanczosScaleTransform",[kCIInputScaleKey:k]).cropped(to:e).bake()
 var pb:CVPixelBuffer!; CVPixelBufferCreate(nil,c0.pixelsWide,c0.pixelsHigh,c0.pixelFormatType,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&pb)
 ctx.render(img.fit(.init(x:0,y:0,width:c0.pixelsWide,height:c0.pixelsHigh)),to:pb,bounds:.init(x:0,y:0,width:c0.pixelsWide,height:c0.pixelsHigh),colorSpace:sRGB)
 var o:MLFeatureProvider!; let inp=try MLDictionaryFeatureProvider(dictionary:[ind.key:pb!]); let t1=try clock.measure{o=try model.prediction(from:inp)}; let t2=try clock.measure{o=try model.prediction(from:inp)}
 let raw=grey(CIImage(cvPixelBuffer:o.featureValue(for:model.modelDescription.outputDescriptionsByName.keys.first!)!.imageBufferValue!,options:[.colorSpace:NSNull()]))
 let mmx=raw.f("CIAreaMinMaxRed",[kCIInputExtentKey:CIVector(cgRect:raw.extent)]); var b=[Float](repeating:0,count:4); ctx.render(mmx,toBitmap:&b,rowBytes:16,bounds:.init(x:0,y:0,width:1,height:1),format:.RGBAf,colorSpace:nil)
 let (lo,hi)=(b[0],b[1]); let dep=raw.f("CIColorMatrix",["inputRVector":CIVector(x:CGFloat(1/(hi-lo)),y:0,z:0,w:0),"inputGVector":CIVector(x:CGFloat(1/(hi-lo)),y:0,z:0,w:0),"inputBVector":CIVector(x:CGFloat(1/(hi-lo)),y:0,z:0,w:0),"inputBiasVector":CIVector(x:CGFloat(-lo/(hi-lo)),y:CGFloat(-lo/(hi-lo)),z:CGFloat(-lo/(hi-lo)),w:0)]).cropped(to:raw.extent).bake()
 let focus=px(dep,fx,fy); print(name,Int(e.width),"x",Int(e.height),"depth first",Int(ms(t1)),"ms, again",Int(ms(t2)),"ms raw range",lo,hi,"focus",focus,"bottom",px(dep,0.5,0.03),"top",px(dep,0.5,0.97))
 let h=ImageRequestHandler(ctx.createCGImage(img,from:e,format:.RGBA8,colorSpace:sRGB)!); var lowM=CIImage(color:.black).cropped(to:.init(x:0,y:0,width:512,height:512)); var hasMask=false
 if let ob=try await h.perform(GenerateForegroundInstanceMaskRequest()),!ob.allInstances.isEmpty { let l=grey(CIImage(cvPixelBuffer:try ob.generateMask(for:ob.allInstances),options:[.colorSpace:NSNull()])).bake(); if px(l,fx,fy)>0.5 {lowM=l;hasMask=true} }
 let R=0.02*Double(max(e.width,e.height)), zone=Float(0.06), fall=Float(0.45)
 // naive: depth only
 func lockD(_ l:CIImage)->CIImage{ guided(l,img).f("CIMinimumCompositing",[kCIInputBackgroundImageKey:mm(l,"CIMorphologyMaximum",3).blur(0.7).fit(e)]).f("CIMaximumCompositing",[kCIInputBackgroundImageKey:mm(l,"CIMorphologyMinimum",3).blur(0.7).fit(e)]).cropped(to:e) }
 let dOld=guided(dep,img).bake(), cocOld=col("cocMap",e,[dOld,focus,zone,fall]).bake(); let dUp=lockD(dep).bake(), cocN=col("cocMap",e,[dUp,focus,zone,fall]).bake()
 // mask-aware: fill background depth behind and around the subject, so its soft edge does not count
 let mask=hasMask ? locked(lowM,img).bake() : CIImage(color:.black).cropped(to:e)
 let mL=mm(lowM.fit(dep.extent),"CIMorphologyMaximum",6).bake()
 let fill=col("divide",dep.extent,[col("mul1m",dep.extent,[dep,mL]).blur(20),col("mul1m",dep.extent,[CIImage(color:.white).cropped(to:dep.extent),mL]).blur(20),dep,mL.blur(1.5)])
 let bg=hasMask ? lockD(fill).bake() : dUp
 let cl=col("cocMap",dep.extent,[hasMask ? fill : dep,focus,zone,fall]).bake(); let coc=lockD(mm(mm(cl,"CIMorphologyMaximum",3),"CIMorphologyMinimum",3).cropped(to:cl.extent).bake()).bake()
 func v1(_ r:Double)->CIImage{img.clampedToExtent().f("CIMaskedVariableBlur",["inputMask":cocN,"inputRadius":r/2]).cropped(to:e)}
 func v2(_ r:Double)->CIImage{ let s=CGRect(x:0,y:0,width:floor(e.width/4),height:floor(e.height/4)); let m=mm(mask.fit(s),"CIMorphologyMaximum",3), w=col("mul1m",s,[CIImage(color:.white).cropped(to:s),m])
  var filled=img; for sg in [48.0,16,5]{ let n=col("mul1m",s,[img.fit(s),m]).blur(sg), d=w.blur(sg); let q=n.f("CIDivideBlendMode",[:]); _=q; let ki=div3(n,d,s).fit(e); filled=over(filled,ki,m.fit(e),sg==48 ? nil : d.fit(e)) }
  let bl=filled.clampedToExtent().f("CIMaskedVariableBlur",["inputMask":coc,"inputRadius":r/2]).cropped(to:e); return col("compose",e,[img,bl,coc,mask,Float(r)]) }
 func v3(_ r:Double,_ taps:Float,_ sc:CGFloat,_ boost:Float=0)->CIImage{ let s=CGRect(x:0,y:0,width:floor(e.width*sc),height:floor(e.height*sc)); let rs=Float(r)*Float(sc)
  let im=img.fit(s).clampedToExtent(), cc=coc.fit(s).clampedToExtent(), mk=mask.fit(s).clampedToExtent()
  let g=ks["gather"]!.apply(extent:s,roiCallback:{_,rr in rr.insetBy(dx:-CGFloat(rs)-2,dy:-CGFloat(rs)-2)},arguments:[im,cc,mk,rs,taps,boost])!
  return col("compose",e,[img,(sc<1 ? g.blur(0.7) : g).fit(e),coc,mask,Float(r)]) }
 let td=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:Int(e.width),height:Int(e.height),mipmapped:false); td.usage=[.shaderRead,.shaderWrite]; let tex=dev.makeTexture(descriptor:td)!
 func time(_ n:String,_ mk:(Double)->CIImage){ var ts:[Double]=[]; for i in 0..<14{ let im=mk(R*(0.9+0.01*Double(i))); let d=clock.measure{ let t=try! ctx.startTask(toRender:im,to:CIRenderDestination(mtlTexture:tex,commandBuffer:nil)); _=try! t.waitUntilCompleted() }; if i>3{ts.append(ms(d))} }; print("  ",n,String(format:"%.1f ms median",ts.sorted()[ts.count/2])) }
 if ProcessInfo.processInfo.environment["FULL"] != nil { time("full size half-res 96",{v3($0,96,0.5,4)}); time("full size full-res 96",{v3($0,96,1,4)}) } else {
  
  func v3x(_ c:CIImage)->CIImage{ let s=CGRect(x:0,y:0,width:floor(e.width/2),height:floor(e.height/2)); let g=ks["gather"]!.apply(extent:s,roiCallback:{_,r in r.insetBy(dx:-60,dy:-60)},arguments:[img.fit(s).clampedToExtent(),c.fit(s).clampedToExtent(),mask.fit(s).clampedToExtent(),Float(R/2),Float(96),Float(4)])!; return col("compose",e,[img,g.blur(0.7).fit(e),c,mask,Float(R)]) }
  v3x(cocOld).save("out/\(name)-old.jpg"); v3(R,96,0.5,4).save("out/\(name)-new96.jpg"); v3(R,64,0.5,4).save("out/\(name)-new64.jpg"); v3(R,48,0.5,4).save("out/\(name)-new48.jpg") }
}
func div3(_ n:CIImage,_ d:CIImage,_ s:CGRect)->CIImage{ (extra["div3"] as! CIColorKernel).apply(extent:s,arguments:[n,d])! }
func over(_ base:CIImage,_ f:CIImage,_ m:CIImage,_ conf:CIImage?)->CIImage{ (extra["over"] as! CIColorKernel).apply(extent:base.extent,arguments:[base,f,m,conf ?? CIImage(color:.white).cropped(to:base.extent)])! }
