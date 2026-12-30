import nl.jos.omi_notulen.SoundLevel;
import java.nio.*;
import java.nio.file.*;

class SoundLevelCheck {
    static ByteBuffer samples(int gain) {
        var b = ByteBuffer.allocate(640).order(ByteOrder.LITTLE_ENDIAN);
        for (int i=0; i<320; i++) b.putShort((short)(300 + gain * Math.sin(i*Math.PI/16)));
        return b.flip();
    }

    static void check(boolean ok) {
        if (!ok) throw new AssertionError();
    }

    public static void main(String[] args) throws Exception {
        var meter = new SoundLevel();
        meter.push(samples(0),16000,false);
        check(meter.take()==0);
        meter.push(samples(100),16000,false);
        double quiet = meter.take();
        meter.push(samples(1200),16000,false);
        meter.push(samples(0),16000,false);
        double voice = meter.take();
        meter.push(samples(18000),16000,false);
        double peak = meter.take();
        check(quiet > 0 && quiet < voice && voice < peak && peak <= 1 && meter.take()==0);
        byte[] mu = new byte[320];
        java.util.Arrays.fill(mu,(byte)255);
        meter.push(ByteBuffer.wrap(mu),8000,true);
        check(meter.take()==0);
        for (int i=0; i<mu.length; i+=2) mu[i]=0;
        meter.push(ByteBuffer.wrap(mu),8000,true);
        check(meter.take()>.9);
        System.out.printf("quiet %.3f, speech %.3f, loud %.3f, silence and mu-law OK%n",quiet,voice,peak);

        var pcm = ByteBuffer.wrap(Files.readAllBytes(Path.of(args[0])));
        meter = new SoundLevel();
        int bars = 0, changes = 0, low = 0, high = 0;
        double prior = 0;
        while(pcm.remaining() >= 4320) {
            meter.push(pcm.slice().limit(4320),48000,false);
            pcm.position(pcm.position()+4320);
            double value = meter.take();
            if(value<.1)low++;
            if(value>.6)high++;
            if(Math.abs(value-prior)>.055)changes++;
            prior=value;
            bars++;
        }
        System.out.printf("%d speech windows, %d quiet, %d strong, %d changes%n",bars,low,high,changes);
        check(bars>100 && low>5 && high>5 && changes>20);
    }
}
