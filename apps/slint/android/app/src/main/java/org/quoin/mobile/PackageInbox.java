package org.quoin.mobile;

import java.io.*;
import java.util.UUID;

/** Android-independent staging boundary; only complete packages become visible to Rust. */
public final class PackageInbox {
    private final File directory;
    private final long byteLimit;
    private final int fileLimit;
    public static final class Budget { private long used; }
    public PackageInbox(File directory) throws IOException { this(directory, 512L * 1024 * 1024, 32); }
    PackageInbox(File directory, long byteLimit, int fileLimit) throws IOException {
        this.directory = directory; this.byteLimit = byteLimit; this.fileLimit = fileLimit;
        if ((!directory.isDirectory() && !directory.mkdirs()) || byteLimit < 1 || fileLimit < 1) throw new IOException("Inbox unavailable");
    }
    public synchronized File stage(InputStream input, Budget budget) throws IOException {
        return stage(input, budget, ".zip");
    }
    synchronized File stage(InputStream input, Budget budget, String suffix) throws IOException {
        if (!".zip".equals(suffix) && !".restore".equals(suffix)) throw new IOException("Invalid staging type");
        if (input == null) throw new IOException("Selection unavailable");
        File[] existing = directory.listFiles();
        if (existing == null) throw new IOException("Inbox unavailable");
        long queued = 0; int count = 0;
        for (File file : existing) { if ((file.getName().endsWith(".zip") || file.getName().endsWith(".restore") || file.getName().endsWith(".folder"))) { queued += sizeOf(file); count++; } }
        if (count >= fileLimit || queued >= byteLimit) throw new IOException("Inbox full");
        File pending = new File(directory, UUID.randomUUID() + ".pending");
        long written = 0;
        try {
            try (OutputStream output = new FileOutputStream(pending)) {
                byte[] buffer = new byte[65536]; int size;
                while ((size = input.read(buffer)) != -1) {
                    if (size == 0) continue;
                    if (size > byteLimit - budget.used || size > byteLimit - queued - written) throw new IOException("Import too large");
                    budget.used += size; written += size;
                    output.write(buffer, 0, size);
                }
            }
            if (written == 0) throw new IOException("Empty package");
            File ready = new File(directory, pending.getName().replace(".pending", suffix));
            if (!pending.renameTo(ready)) throw new IOException("Cannot commit package");
            return ready;
        } finally { pending.delete(); }
    }
    public synchronized void cleanInterrupted() {
        File[] files = directory.listFiles();
        if(files!=null)for(File file:files)if(file.getName().endsWith(".pending")){try{removeStaged(file);}catch(IOException ignored){}}
    }

    synchronized File newTreeStage() throws IOException {
        int count=0;long bytes=0;File[] files=directory.listFiles();if(files==null)throw new IOException("Inbox unavailable");
        for(File file:files)if(file.getName().endsWith(".zip")||file.getName().endsWith(".restore")||file.getName().endsWith(".folder")){count++;bytes+=sizeOf(file);}
        if(count>=fileLimit||bytes>=byteLimit)throw new IOException("Inbox full");
        File stage=new File(directory,UUID.randomUUID()+".pending");if(!stage.mkdir())throw new IOException("Cannot stage folder");return stage;
    }
    synchronized long remainingBytes() throws IOException {
        long bytes=0;File[] files=directory.listFiles();if(files==null)throw new IOException("Inbox unavailable");for(File file:files)if(!file.getName().endsWith(".pending"))bytes+=sizeOf(file);return Math.max(0,byteLimit-bytes);
    }
    File commitTree(File stage) throws IOException {File ready=new File(directory,stage.getName().replace(".pending",".folder"));if(!stage.renameTo(ready))throw new IOException("Cannot commit folder");return ready;}
    void removeStaged(File file) throws IOException {
        java.nio.file.Path root=directory.toPath().toAbsolutePath().normalize(),target=file.toPath().toAbsolutePath().normalize();
        if(target.equals(root)||!target.startsWith(root))throw new IOException("Invalid staging path");
        java.nio.file.Files.walkFileTree(target,new java.nio.file.SimpleFileVisitor<java.nio.file.Path>(){
            @Override public java.nio.file.FileVisitResult visitFile(java.nio.file.Path path,java.nio.file.attribute.BasicFileAttributes attributes)throws IOException{java.nio.file.Files.delete(path);return java.nio.file.FileVisitResult.CONTINUE;}
            @Override public java.nio.file.FileVisitResult postVisitDirectory(java.nio.file.Path path,IOException error)throws IOException{if(error!=null)throw error;java.nio.file.Files.delete(path);return java.nio.file.FileVisitResult.CONTINUE;}
        });
    }
    private long sizeOf(File file)throws IOException {
        if(java.nio.file.Files.isSymbolicLink(file.toPath()))throw new IOException("Linked staging entry");
        if(!file.isDirectory())return file.length();long size=0;File[] files=file.listFiles();if(files==null)throw new IOException("Unreadable stage");for(File child:files)size+=sizeOf(child);return size;
    }
    static boolean safeName(String name){return name!=null&&!name.isEmpty()&&!name.equals(".")&&!name.equals("..")&&!name.endsWith(".")&&!name.endsWith(" ")&&name.chars().noneMatch(c->Character.isISOControl(c)||"/\\:<>\"|?*".indexOf(c)>=0);}
}
