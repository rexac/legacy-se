#import "LCIcon.h"
UIImage *LCIcon(NSString *name,UIColor *color){
 UIGraphicsBeginImageContextWithOptions(CGSizeMake(24,24),NO,0);UIBezierPath *p=[UIBezierPath bezierPath];p.lineWidth=2;p.lineCapStyle=kCGLineCapRound;p.lineJoinStyle=kCGLineJoinRound;
 void(^line)(CGFloat,CGFloat,CGFloat,CGFloat)=^(CGFloat x,CGFloat y,CGFloat xx,CGFloat yy){[p moveToPoint:CGPointMake(x,y)];[p addLineToPoint:CGPointMake(xx,yy)];};
 if([name isEqual:@"menu"]){line(4,6,20,6);line(4,12,20,12);line(4,18,20,18);}
 else if([name isEqual:@"up"]||[name isEqual:@"down"]){BOOL up=[name isEqual:@"up"];CGFloat a=up?7:17,b=up?12:12;line(12,a,12,up?20:4);line(6,b,12,a);line(18,b,12,a);}
 else if([name isEqual:@"chevron-down"]){line(6,9,12,15);line(12,15,18,9);}
 else if([name isEqual:@"chevron-up"]){line(6,15,12,9);line(12,9,18,15);}
 else if([name hasPrefix:@"chevrons-"]){BOOL inward=[name isEqual:@"chevrons-in"];line(7,inward?4:8,12,inward?9:3);line(12,inward?9:3,17,inward?4:8);line(7,inward?20:16,12,inward?15:21);line(12,inward?15:21,17,inward?20:16);}
 else if([name isEqual:@"terminal"]){line(4,6,10,12);line(10,12,4,18);line(12,18,21,18);}
 else if([name isEqual:@"chip"]){[p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(5,5,14,14) cornerRadius:2]];[p appendPath:[UIBezierPath bezierPathWithRect:CGRectMake(9,9,6,6)]];for(int i=8;i<=16;i+=4){line(i,2,i,5);line(i,19,i,22);line(2,i,5,i);line(19,i,22,i);}}
 else if([name isEqual:@"code"]){line(8,6,3,12);line(3,12,8,18);line(16,6,21,12);line(21,12,16,18);line(14,4,10,20);}
 else if([name isEqual:@"search"]){[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3,3,13,13)]];line(14,14,21,21);}
 else if([name isEqual:@"archive"]){[p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3,3,18,5) cornerRadius:1]];[p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(5,8,14,13) cornerRadius:1]];line(10,12,14,12);}
 else if([name isEqual:@"refresh"]){[p addArcWithCenter:CGPointMake(12,12) radius:8 startAngle:3.25 endAngle:5.8 clockwise:YES];line(20,4,20,8);line(20,8,15,8);[p moveToPoint:CGPointMake(20,13)];[p addArcWithCenter:CGPointMake(12,12) radius:8 startAngle:.125 endAngle:2.65 clockwise:YES];line(4,20,4,16);line(4,16,9,16);}
 else if([name isEqual:@"key"]){[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(11,3,10,10)]];line(12,11,3,20);line(3,20,3,16);line(3,16,7,16);}
 else if([name isEqual:@"palette"]){[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3,3,18,18)]];for(NSValue *v in @[[NSValue valueWithCGPoint:CGPointMake(8,9)],[NSValue valueWithCGPoint:CGPointMake(13,7)],[NSValue valueWithCGPoint:CGPointMake(17,11)],[NSValue valueWithCGPoint:CGPointMake(8,14)]]){CGPoint q=v.CGPointValue;[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(q.x-1,q.y-1,2,2)]];}}
 else if([name isEqual:@"image"]){[p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(3,3,18,18) cornerRadius:2]];[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(6,6,4,4)]];line(4,18,14,10);line(14,10,20,16);}
 else if([name isEqual:@"gear"]){for(int i=0;i<24;i++){CGFloat a=i*M_PI/12,r=i%3==1?10:8;CGPoint q=CGPointMake(12+r*cos(a),12+r*sin(a));if(i)[p addLineToPoint:q];else[p moveToPoint:q];}[p closePath];[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9,9,6,6)]];}
 else if([name isEqual:@"run"]){[p moveToPoint:CGPointMake(6,3)];[p addLineToPoint:CGPointMake(20,12)];[p addLineToPoint:CGPointMake(6,21)];[p closePath];}
 else if([name isEqual:@"trash"]){line(3,6,21,6);line(9,3,15,3);[p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(6,6,12,15) cornerRadius:2]];line(10,10,10,17);line(14,10,14,17);}
 else if([name isEqual:@"checklist"]){for(int i=5;i<=19;i+=7){line(2,i,4,i+2);line(4,i+2,8,i-2);line(11,i,21,i);}}
 else if([name isEqual:@"shield"]){[p moveToPoint:CGPointMake(12,2)];[p addLineToPoint:CGPointMake(21,6)];[p addLineToPoint:CGPointMake(20,14)];[p addQuadCurveToPoint:CGPointMake(12,22) controlPoint:CGPointMake(18,19)];[p addQuadCurveToPoint:CGPointMake(4,14) controlPoint:CGPointMake(6,19)];[p addLineToPoint:CGPointMake(3,6)];[p closePath];line(8,12,11,15);line(11,15,16,9);}
 else if([name isEqual:@"check"]){line(4,12,9,17);line(9,17,20,6);}
 else if([name isEqual:@"chevron-right"]){line(9,6,15,12);line(15,12,9,18);}
 else if([name isEqual:@"stop-fill"]){[color setFill];[[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4,4,16,16) cornerRadius:3] fill];}
 else if([name isEqual:@"activity"]){[p moveToPoint:CGPointMake(2,12)];[p addLineToPoint:CGPointMake(6,12)];[p addLineToPoint:CGPointMake(9,3)];[p addLineToPoint:CGPointMake(15,21)];[p addLineToPoint:CGPointMake(18,12)];[p addLineToPoint:CGPointMake(22,12)];}
 else if([name isEqual:@"stop"]){[p appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(6,6,12,12) cornerRadius:2]];}
 else if([name isEqual:@"branch"]){line(7,5,7,17);line(7,13,17,8);line(17,8,17,5);for(NSValue *v in @[[NSValue valueWithCGPoint:CGPointMake(7,4)],[NSValue valueWithCGPoint:CGPointMake(7,19)],[NSValue valueWithCGPoint:CGPointMake(17,4)]]){CGPoint q=v.CGPointValue;[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(q.x-2,q.y-2,4,4)]];}}
 else if([name isEqual:@"edit"]){line(5,18,18,5);line(5,18,4,21);line(4,21,8,20);line(7,21,21,21);line(15,5,18,8);}
 else if([name isEqual:@"target"]){[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3,3,18,18)]];[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(7,7,10,10)]];[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(11,11,2,2)]];}
 else if([name isEqual:@"message"]){[p moveToPoint:CGPointMake(4,4)];[p addLineToPoint:CGPointMake(20,4)];[p addLineToPoint:CGPointMake(20,17)];[p addLineToPoint:CGPointMake(9,17)];[p addLineToPoint:CGPointMake(4,21)];[p closePath];}
 else if([name isEqual:@"send"]){[p moveToPoint:CGPointMake(3,10)];[p addLineToPoint:CGPointMake(21,3)];[p addLineToPoint:CGPointMake(14,21)];[p addLineToPoint:CGPointMake(10,14)];[p closePath];line(10,14,21,3);}
 else if([name isEqual:@"sun"]){[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(8,8,8,8)]];for(int i=0;i<8;i++){CGFloat a=i*M_PI/4;line(12+8*cos(a),12+8*sin(a),12+10*cos(a),12+10*sin(a));}}
 else if([name isEqual:@"moon"]){[p moveToPoint:CGPointMake(20,14)];[p addCurveToPoint:CGPointMake(10,4) controlPoint1:CGPointMake(10,17) controlPoint2:CGPointMake(7,9)];[p addCurveToPoint:CGPointMake(20,14) controlPoint1:CGPointMake(-3,7) controlPoint2:CGPointMake(7,29)];}
 else if([name isEqual:@"folder"]){[p moveToPoint:CGPointMake(3,7)];[p addLineToPoint:CGPointMake(3,20)];[p addLineToPoint:CGPointMake(21,20)];[p addLineToPoint:CGPointMake(21,7)];[p addLineToPoint:CGPointMake(12,7)];[p addLineToPoint:CGPointMake(9,4)];[p addLineToPoint:CGPointMake(3,4)];[p closePath];}
 else if([name isEqual:@"more"]){for(int i=0;i<3;i++)[p appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(4+i*7,11,2,2)]];}
 else if([name isEqual:@"close"]){line(5,5,19,19);line(5,19,19,5);}
 else if([name isEqual:@"settings"]){line(3,6,21,6);line(3,12,21,12);line(3,18,21,18);line(8,3,8,9);line(16,9,16,15);line(9,15,9,21);}
 else if([name isEqual:@"attachment"]){
  // Paperclip geometry from the WebUI's Lucide icon (24-point view box).
  line(13.234,20.252,21,12.3);
  [p moveToPoint:CGPointMake(16,6)];
  [p addLineToPoint:CGPointMake(7.586,14.586)];
  [p addArcWithCenter:CGPointMake(9,16) radius:2 startAngle:-3*M_PI/4 endAngle:-7*M_PI/4 clockwise:NO];
  [p addLineToPoint:CGPointMake(18.828,8.828)];
  [p addArcWithCenter:CGPointMake(16,6) radius:4 startAngle:M_PI/4 endAngle:-3*M_PI/4 clockwise:NO];
  [p addLineToPoint:CGPointMake(4.757,11.757)];
  [p addArcWithCenter:CGPointMake(9,16) radius:6 startAngle:-3*M_PI/4 endAngle:-7*M_PI/4 clockwise:NO];
 }
 else {line(5,12,19,12);line(12,5,12,19);}
 [color setStroke];[p stroke];UIImage *image=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();CGFloat size=[@[@"menu",@"moon",@"sun",@"more"] containsObject:name]?20:[name isEqual:@"settings"]?14:16;UIGraphicsBeginImageContextWithOptions(CGSizeMake(size,size),NO,0);[image drawInRect:CGRectMake(0,0,size,size)];UIImage *sized=UIGraphicsGetImageFromCurrentImageContext();UIGraphicsEndImageContext();return [sized imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}
