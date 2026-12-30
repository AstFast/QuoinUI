package org.quoin.mobile;

import android.content.ContentResolver;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import java.io.*;
import java.util.*;
import java.util.function.BooleanSupplier;

/** Copies one granted document tree to a private, atomically visible staging folder. */
final class TreeImporter {
    private static final int MAX_ENTRIES=20000,MAX_DEPTH=32;
    private static final String[] COLUMNS={DocumentsContract.Document.COLUMN_DOCUMENT_ID,DocumentsContract.Document.COLUMN_DISPLAY_NAME,DocumentsContract.Document.COLUMN_MIME_TYPE};
    private static final class Directory {final String id;final File output;final int depth;Directory(String id,File output,int depth){this.id=id;this.output=output;this.depth=depth;}}
    static File copy(ContentResolver resolver,Uri tree,PackageInbox inbox,BooleanSupplier cancelled)throws IOException{
        if(tree==null||!"content".equals(tree.getScheme()))throw new IOException("Invalid document tree");
        File stage=inbox.newTreeStage();boolean committed=false;
        try{
            long room=inbox.remainingBytes(),written=0;int count=0;
            Deque<Directory> todo=new ArrayDeque<>();Set<String> visited=new HashSet<>();
            todo.add(new Directory(DocumentsContract.getTreeDocumentId(tree),stage,0));
            while(!todo.isEmpty()){
                if(cancelled.getAsBoolean())throw new IOException("Import cancelled");
                Directory dir=todo.removeFirst();if(dir.depth>MAX_DEPTH||!visited.add(dir.id))throw new IOException("Tree cycle or depth limit");
                Uri children=DocumentsContract.buildChildDocumentsUriUsingTree(tree,dir.id);Set<String> names=new HashSet<>();
                try(Cursor cursor=resolver.query(children,COLUMNS,null,null,null)){
                    if(cursor==null)throw new IOException("Unreadable document tree");
                    while(cursor.moveToNext()){
                        if(++count>MAX_ENTRIES||cancelled.getAsBoolean())throw new IOException("Tree count limit or cancellation");
                        String id=cursor.getString(0),name=cursor.getString(1),mime=cursor.getString(2);
                        if(id==null||!PackageInbox.safeName(name)||!names.add(name.toUpperCase(Locale.ROOT)))throw new IOException("Unsafe or duplicate document name");
                        File destination=new File(dir.output,name);
                        if(DocumentsContract.Document.MIME_TYPE_DIR.equals(mime)){
                            if(!destination.mkdir())throw new IOException("Cannot stage directory");
                            todo.add(new Directory(id,destination,dir.depth+1));continue;
                        }
                        Uri document=DocumentsContract.buildDocumentUriUsingTree(tree,id);
                        try(InputStream input=resolver.openInputStream(document);OutputStream output=new FileOutputStream(destination)){
                            if(input==null)throw new IOException("Unreadable document");byte[] buffer=new byte[65536];int size;
                            while((size=input.read(buffer))!=-1){
                                if(cancelled.getAsBoolean()||size>room-written)throw new IOException("Tree size limit or cancellation");
                                if(size==0)continue;output.write(buffer,0,size);written+=size;
                            }
                        }
                    }
                }
            }
            File ready=inbox.commitTree(stage);committed=true;return ready;
        }finally{if(!committed)inbox.removeStaged(stage);}
    }
}
