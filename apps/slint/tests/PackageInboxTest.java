package org.quoin.mobile;
import java.io.*;
import java.nio.file.*;
public class PackageInboxTest {
    interface Operation { void run() throws Exception; }
    static void fails(Operation operation) throws Exception { try { operation.run(); } catch (IOException expected) { return; } throw new AssertionError("Expected rejection"); }
    static void check(boolean condition) { if (!condition) throw new AssertionError(); }
    public static void main(String[] args) throws Exception {
        File directory=Files.createTempDirectory("quoin-inbox-test").toFile();
        try {
            PackageInbox inbox=new PackageInbox(directory, 8, 2);
            File good=inbox.stage(new ByteArrayInputStream(new byte[]{1,2,3}),new PackageInbox.Budget());
            check(good.getName().endsWith(".zip") && good.length()==3);
            fails(()->inbox.stage(new ByteArrayInputStream(new byte[9]),new PackageInbox.Budget()));
            fails(()->inbox.stage(new ByteArrayInputStream(new byte[0]),new PackageInbox.Budget()));
            fails(()->inbox.stage(null,new PackageInbox.Budget()));
            check(directory.listFiles().length==1);
            PackageInbox.Budget batch=new PackageInbox.Budget();
            good.delete();
            File first=inbox.stage(new ByteArrayInputStream(new byte[5]),batch); first.delete();
            fails(()->inbox.stage(new ByteArrayInputStream(new byte[4]),batch));
            check(directory.listFiles().length==0);
            inbox.stage(new ByteArrayInputStream(new byte[1]),new PackageInbox.Budget());
            inbox.stage(new ByteArrayInputStream(new byte[1]),new PackageInbox.Budget());
            fails(()->inbox.stage(new ByteArrayInputStream(new byte[1]),new PackageInbox.Budget()));
            File interrupted=new File(directory,"interrupted.pending"); Files.write(interrupted.toPath(),new byte[]{1});inbox.cleanInterrupted();
            check(!interrupted.exists() && directory.listFiles().length==2);
            for(File file:directory.listFiles())inbox.removeStaged(file);
            File tree=inbox.newTreeStage();
            File child=new File(tree,"mod");check(child.mkdir());
            Files.write(new File(child,"game.mod").toPath(),new byte[6]);
            File ready=inbox.commitTree(tree);
            check(ready.isDirectory()&&ready.getName().endsWith(".folder")&&inbox.remainingBytes()==2);
            fails(()->inbox.stage(new ByteArrayInputStream(new byte[3]),new PackageInbox.Budget()));
            File abandoned=inbox.newTreeStage();check(new File(abandoned,"nested").mkdir());
            inbox.cleanInterrupted();check(!abandoned.exists()&&ready.exists());
            check(PackageInbox.safeName("game.mod")&&!PackageInbox.safeName("../escape")&&!PackageInbox.safeName("bad\\name")&&!PackageInbox.safeName("trailing."));
            fails(()->inbox.removeStaged(directory));
            inbox.removeStaged(ready);check(directory.listFiles().length==0);
            System.out.println("PASS: folder commit/quota, nested cleanup, unsafe names, root guard; completed staging, per-file/queue/batch bounds, empty/null rejection, pending cleanup, count limit");
        } finally { for(File file:directory.listFiles())file.delete();directory.delete(); }
    }
}
