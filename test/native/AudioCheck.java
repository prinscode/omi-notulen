import nl.jos.omi_notulen.*;
import java.io.*;
import kotlin.Unit;

class AudioCheck {
 public static void main(String[] args) throws Exception {
   var out = new AudioFile(new File(args[1]),21);
   int[] gaps={0};
   var packets=new Packets(()->{gaps[0]++;return Unit.INSTANCE;}, b->{out.add(b);return Unit.INSTANCE;});
   var input=new DataInputStream(new FileInputStream(args[0]));
   int seq=65530, frames=0;
   while(input.available()>0){
     int n=input.readInt();
     int idx=0;
     while(n>0){
       int len=Math.min(n,64);
       var b=new byte[len+3];
       b[0]=(byte)seq;b[1]=(byte)(seq>>8);b[2]=(byte)idx++;
       input.readFully(b,3,len);
       packets.push(b);seq++;n-=len;
     }
     frames++;
   }
   packets.finish();out.close();
   if(gaps[0]!=0 || out.getMs()!=20*frames)throw new AssertionError();
   System.out.println(frames+" Opus frames OK, duration "+out.getMs());
   packets.push(new byte[]{1,0,0,1});
   if(gaps[0]!=1)throw new AssertionError();
   var pcm=new AudioFile(new File(args[1]+".wav"),0);
   pcm.add(new byte[32000]);pcm.close();
   if(pcm.getMs()!=1000)throw new AssertionError();
 }
}
