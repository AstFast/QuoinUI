import android.view.*;
import android.os.SystemClock;
import java.lang.reflect.*;
public class QuoinInputProbe {
 static Object manager;static Method inject;static long start;
 static void send(int action,int[] ids,float[] xs,float[] ys)throws Exception{
  MotionEvent.PointerProperties[] p=new MotionEvent.PointerProperties[ids.length];MotionEvent.PointerCoords[] c=new MotionEvent.PointerCoords[ids.length];
  for(int i=0;i<ids.length;i++){p[i]=new MotionEvent.PointerProperties();p[i].id=ids[i];p[i].toolType=MotionEvent.TOOL_TYPE_FINGER;c[i]=new MotionEvent.PointerCoords();c[i].x=xs[i];c[i].y=ys[i];c[i].pressure=1;c[i].size=1;}
  long now=SystemClock.uptimeMillis();if(action==0)start=now;
  MotionEvent e=MotionEvent.obtain(start,now,action,ids.length,p,c,0,0,1,1,0,0,InputDevice.SOURCE_TOUCHSCREEN,0);
  if(!Boolean.TRUE.equals(inject.invoke(manager,e,2)))throw new IllegalStateException("Injection rejected");e.recycle();
 }
 static void one(int action,float x,float y)throws Exception{send(action,new int[]{0},new float[]{x},new float[]{y});}
 public static void main(String[] a)throws Exception{
  Class<?> cls=Class.forName("android.hardware.input.InputManager");manager=cls.getMethod("getInstance").invoke(null);inject=cls.getMethod("injectInputEvent",InputEvent.class,int.class);
  float x=Float.parseFloat(a[0]),y=Float.parseFloat(a[1]),z=Float.parseFloat(a[2]);
  if(a.length>5 && a[3].equals("menu")){
   float mx=Float.parseFloat(a[4]),my=Float.parseFloat(a[5]);
   one(0,x,y);send(261,new int[]{0,1},new float[]{x,mx},new float[]{y,my});
   send(6,new int[]{0,1},new float[]{x,mx},new float[]{y,my});send(1,new int[]{1},new float[]{mx},new float[]{my});
   System.out.println("Opened menu with second finger while holding a game key; expected one balanced press/release pair");return;
  }
  if(a.length>3 && a[3].equals("hold")){
   one(0,x,y);send(261,new int[]{0,1},new float[]{x,x},new float[]{y,z});
   System.out.println("Holding two distinct buttons for 20 seconds");Thread.sleep(20000);
   send(6,new int[]{0,1},new float[]{x,x},new float[]{y,z});send(1,new int[]{1},new float[]{x},new float[]{z});return;
  }
  for(int i=0;i<10;i++){one(0,x,y);one(1,x,y);}
  one(0,x,y);send(261,new int[]{0,1},new float[]{x,x},new float[]{y,z});send(6,new int[]{0,1},new float[]{x,x},new float[]{y,z});send(1,new int[]{1},new float[]{x},new float[]{z});
  one(0,x,y);send(261,new int[]{0,1},new float[]{x,x+4},new float[]{y,y});send(6,new int[]{0,1},new float[]{x,x+4},new float[]{y,y});send(1,new int[]{1},new float[]{x+4},new float[]{y});
  one(0,x,z);one(3,x,z);
  System.out.println("Injected 10 fast taps, two-key chord, shared-key fingers and cancel; expected 14 press/release pairs");
 }
}
