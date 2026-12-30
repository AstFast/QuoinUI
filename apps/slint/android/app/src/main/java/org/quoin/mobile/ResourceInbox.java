package org.quoin.mobile;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.UUID;

/** Complete private copies only; provider filenames never become destination paths. */
public final class ResourceInbox {
    private final File directory;
    private static boolean cleaned;
    public ResourceInbox(File directory)throws IOException {
        this.directory=directory;
        if(!directory.isDirectory()&&!directory.mkdirs())throw new IOException("Resource inbox unavailable");
        synchronized(ResourceInbox.class) {
            if(!cleaned) {
                File[] files=directory.listFiles();
                if(files!=null)for(File file:files)if(file.isFile()&&file.getName().endsWith(".pending"))file.delete();
                cleaned=true;
            }
        }
    }
    public synchronized File stage(InputStream input,String name,int kind)throws IOException {
        return stage(input,name,kind,()->false);
    }
    public synchronized File stage(InputStream input,String name,int kind,java.util.function.BooleanSupplier cancelled)throws IOException {
        if(input==null || name==null || (kind!=0&&kind!=1))throw new IOException("Invalid resource selection");
        String ext=name.substring(name.lastIndexOf('.')+1).toLowerCase(Locale.ROOT);
        if(kind==1?!ext.equals("sf2"):!(ext.equals("bbf")||ext.equals("ttf")||ext.equals("otf")||ext.equals("ttc")))throw new IOException("Unsupported resource type");
        long limit=(kind==0?32L:128L)*1024*1024;
        File[] queued=directory.listFiles();if(queued==null)throw new IOException("Resource inbox unavailable");
        long bytes=0;int count=0;
        for(File file:queued){if(file.getName().endsWith(".pending"))continue;bytes+=file.length();if(!file.getName().endsWith(".name"))count++;}
        if(count>=32 || bytes>=256L*1024*1024)throw new IOException("Resource inbox full");
        String token=UUID.randomUUID().toString();File pending=new File(directory,token+".pending");File metadata=new File(directory,token+".name");
        File target=new File(directory,token+"."+ext);boolean committed=false;
        try {
            long written=0;
            try(OutputStream out=new FileOutputStream(pending)) {
                byte[] buffer=new byte[65536];int n;
                while((n=input.read(buffer))!=-1){if(cancelled.getAsBoolean())throw new IOException("Import cancelled");if(n==0)continue;if(n>limit-written || n>256L*1024*1024-bytes-written)throw new IOException("Resource too large");out.write(buffer,0,n);written+=n;}
            }
            if(written==0)throw new IOException("Empty resource");
            StringBuilder display=new StringBuilder();
            for(int i=0;i<name.length()&&display.length()<160;i++){char c=name.charAt(i);if(!Character.isISOControl(c)&&c!='/'&&c!='\\')display.append(c);}
            try(OutputStream out=new FileOutputStream(metadata)){out.write(display.toString().trim().getBytes(StandardCharsets.UTF_8));}
            if(cancelled.getAsBoolean())throw new IOException("Import cancelled");
            if(!pending.renameTo(target))throw new IOException("Cannot commit resource");committed=true;return target;
        }finally{pending.delete();if(!committed)metadata.delete();}
    }
}
