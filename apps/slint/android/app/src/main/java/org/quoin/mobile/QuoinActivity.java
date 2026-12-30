package org.quoin.mobile;

import android.app.NativeActivity;
import android.app.AlertDialog;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Build;
import java.io.*;
import java.util.concurrent.atomic.AtomicBoolean;

public class QuoinActivity extends NativeActivity {
    static { System.loadLibrary("quoin_mobile"); }
    private native void suspendSession();
    private native void resumeHost();
    private native boolean hasSession();
    private native void stopSession();
    private final AtomicBoolean importing = new AtomicBoolean(false);
    private final AtomicBoolean choosing = new AtomicBoolean(false);
    private PackageInbox inbox;
    private Object backCallback;
    private volatile String interfaceLanguage=java.util.Locale.getDefault().toLanguageTag();
    public String getSystemLanguage(){return java.util.Locale.getDefault().toLanguageTag();}
    public void setInterfaceLanguage(String language){interfaceLanguage=language;}
    private String tr(String zh,String en,String ja,String ko){String language=interfaceLanguage.toLowerCase(java.util.Locale.ROOT);return language.startsWith("zh")?zh:language.startsWith("ja")?ja:language.startsWith("ko")?ko:en;}
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        if (Build.VERSION.SDK_INT>=33) backCallback=ModernBack.register(this);
        try { inbox = new PackageInbox(new File(getFilesDir(), "inbox")); inbox.cleanInterrupted(); }
        catch (IOException error) { showImportError(); }
    }
    @Override protected void onDestroy() {
        if (Build.VERSION.SDK_INT>=33 && backCallback!=null) ModernBack.unregister(this,backCallback);
        super.onDestroy();
    }
    private static final class ModernBack {
        static Object register(QuoinActivity activity) {
            android.window.OnBackInvokedCallback callback=activity::requestNavigationBack;
            activity.getOnBackInvokedDispatcher().registerOnBackInvokedCallback(android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT,callback);
            return callback;
        }
        static void unregister(QuoinActivity activity,Object callback) {activity.getOnBackInvokedDispatcher().unregisterOnBackInvokedCallback((android.window.OnBackInvokedCallback)callback);}
    }
    @Override protected void onPause() { suspendSession(); super.onPause(); }
    @Override protected void onResume() { super.onResume(); resumeHost(); }
    private native void requestNavigationBack();
    @Override public void onBackPressed() { requestNavigationBack(); }
    public void closeApplication() { runOnUiThread(()->finish()); }
    public void showMessage(String message) {
        runOnUiThread(()->android.widget.Toast.makeText(getApplicationContext(),message,android.widget.Toast.LENGTH_LONG).show());
    }
    private void showImportError() {
        runOnUiThread(() -> android.widget.Toast.makeText(getApplicationContext(), tr("导入失败：文件无法读取、暂存空间不足或超过大小限制","Import failed: unreadable file, insufficient space or size limit exceeded","取り込みに失敗しました。読み取り権限・空き容量・容量制限を確認してください。","가져오지 못했습니다. 읽기 권한, 여유 공간 및 크기 제한을 확인하세요."), android.widget.Toast.LENGTH_LONG).show());
    }
    public void pickGames() {
        runOnUiThread(() -> {
            if(inbox==null || importing.get() || !choosing.compareAndSet(false,true))return;
            new AlertDialog.Builder(this).setTitle(tr("导入游戏与资源","Import games and resources","ゲームとリソースを取り込む","게임 및 리소스 가져오기"))
                .setItems(new String[]{tr("选择 ZIP 游戏包（可多选）","Select ZIP packages (multiple)","ZIPパッケージを選択（複数可）","ZIP 패키지 선택(여러 개 가능)"),tr("选择完整游戏文件夹","Select complete game folder","ゲームフォルダー全体を選択","전체 게임 폴더 선택")},(dialog,which)->{
                    try {
                        Intent intent;
                        if(which==1){intent=new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE);}
                        else {intent=new Intent(Intent.ACTION_OPEN_DOCUMENT);intent.setType("*/*");intent.putExtra(Intent.EXTRA_MIME_TYPES,new String[]{"application/zip","application/x-zip-compressed","application/octet-stream"});intent.addCategory(Intent.CATEGORY_OPENABLE);intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE,true);}
                        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                        startActivityForResult(intent,which==1?87:81);
                    }catch(Exception error){choosing.set(false);showImportError();}
                }).setOnCancelListener(dialog->choosing.set(false)).show();
        });
    }
    public void pickResource(int kind) {
        runOnUiThread(()->{
            if((kind!=0&&kind!=1)||importing.get()||!choosing.compareAndSet(false,true))return;
            try {Intent intent=new Intent(Intent.ACTION_OPEN_DOCUMENT);intent.setType("*/*");intent.addCategory(Intent.CATEGORY_OPENABLE);intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);startActivityForResult(intent,kind==0?88:89);}
            catch(Exception error){choosing.set(false);showImportError();}
        });
    }
    public void haptic() { runOnUiThread(()->{if(!isFinishing())getWindow().getDecorView().performHapticFeedback(android.view.HapticFeedbackConstants.VIRTUAL_KEY);}); }
    public void exportGames() {createDocument(86,"application/zip","quoin-games-export.zip");}
    public void exportScreenshot() {createDocument(85,"image/png","quoin-screenshot.png");}
    public void exportLibrary() {createDocument(83,"application/zip","quoin-library-backup.zip");}
    public void pickBackup() {
        runOnUiThread(()->{
            if (inbox==null || importing.get() || !choosing.compareAndSet(false,true))return;
            try {Intent intent=new Intent(Intent.ACTION_OPEN_DOCUMENT);intent.setType("application/zip");intent.addCategory(Intent.CATEGORY_OPENABLE);startActivityForResult(intent,84);}
            catch(Exception error){choosing.set(false);showImportError();}
        });
    }
    private void createDocument(int request,String mime,String name) {
        runOnUiThread(()->{
            if (!choosing.compareAndSet(false,true))return;
            try {Intent intent=new Intent(Intent.ACTION_CREATE_DOCUMENT);intent.addCategory(Intent.CATEGORY_OPENABLE);intent.setType(mime);intent.putExtra(Intent.EXTRA_TITLE,name);startActivityForResult(intent,request);}
            catch(Exception error){choosing.set(false);showImportError();}
        });
    }
    public void exportDiagnostics() {
        runOnUiThread(() -> {
            if (!choosing.compareAndSet(false, true)) return;
            try {
                Intent intent=new Intent(Intent.ACTION_CREATE_DOCUMENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                intent.setType("application/json");
                intent.putExtra(Intent.EXTRA_TITLE,"quoin-diagnostics.json");
                startActivityForResult(intent,82);
            } catch(Exception error){choosing.set(false);showImportError();}
        });
    }
    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if(request==88||request==89) {
            choosing.set(false);
            if(result!=RESULT_OK||data==null||data.getData()==null||!importing.compareAndSet(false,true))return;
            Uri uri=data.getData();
            new Thread(()->{
                try {
                    if(!"content".equals(uri.getScheme()))throw new IOException("Invalid selection");
                    String name=null;
                    try(android.database.Cursor cursor=getContentResolver().query(uri,new String[]{android.provider.OpenableColumns.DISPLAY_NAME},null,null,null)) {
                        if(cursor!=null&&cursor.moveToFirst())name=cursor.getString(0);
                    }
                    try(InputStream input=getContentResolver().openInputStream(uri)){new ResourceInbox(new File(getFilesDir(),"resource-inbox")).stage(input,name,request==89?1:0,()->isFinishing()||isDestroyed());}
                }catch(Exception error){runOnUiThread(()->android.widget.Toast.makeText(getApplicationContext(),tr("资源导入失败：请检查格式、大小与读取权限","Resource import failed: check format, size and read permission","リソースを取り込めません。形式・容量・読み取り権限を確認してください。","리소스를 가져오지 못했습니다. 형식, 크기 및 읽기 권한을 확인하세요."),android.widget.Toast.LENGTH_LONG).show());}
                finally{importing.set(false);}
            },"quoin-resource-import").start();return;
        }
        if (request == 82 || request == 83 || request == 85 || request == 86) {
            choosing.set(false);
            if (result == RESULT_OK && data != null && data.getData() != null) {
                final Uri destination=data.getData();
                final String sourceName=request==83?"quoin-library-backup.zip":request==86?"quoin-games-export.zip":request==85?"quoin-screenshot.png":"quoin-diagnostics.json";
                new Thread(() -> {
                    try (InputStream input=new FileInputStream(new File(getFilesDir(),sourceName));OutputStream output=getContentResolver().openOutputStream(destination,"wt")) {
                        if (output==null) throw new IOException("Destination unavailable");
                        byte[] buffer=new byte[4096];int size;
                        while((size=input.read(buffer))!=-1)output.write(buffer,0,size);
                    }catch(Exception error){runOnUiThread(()->android.widget.Toast.makeText(getApplicationContext(),tr("文件导出失败","File export failed","ファイルを書き出せませんでした","파일을 내보내지 못했습니다"),android.widget.Toast.LENGTH_LONG).show());}
                },"quoin-export").start();
            }
            return;
        }
        if (request==87) {
            choosing.set(false);
            if(result!=RESULT_OK || data==null || data.getData()==null || !importing.compareAndSet(false,true))return;
            final Uri tree=data.getData();
            new Thread(()->{
                try {TreeImporter.copy(getContentResolver(),tree,inbox,()->isFinishing()||isDestroyed());}
                catch(Exception error){showImportError();}finally{importing.set(false);}
            },"quoin-folder-import").start();
            return;
        }
        if (request != 81 && request != 84) return;
        choosing.set(false);
        if (result != RESULT_OK || data == null || !importing.compareAndSet(false, true)) return;
        new Thread(() -> {
            try {
                int count = request==84?1:data.getClipData() == null ? 1 : data.getClipData().getItemCount();
                if (count < 1 || count > 32) throw new IOException("Too many packages");
                PackageInbox.Budget budget = new PackageInbox.Budget();
                for (int i = 0; i < count; i++) {
                    if (isFinishing() || isDestroyed()) break;
                    Uri uri = data.getClipData() == null ? data.getData() : data.getClipData().getItemAt(i).getUri();
                    if (uri == null || !"content".equals(uri.getScheme())) throw new IOException("Invalid selection");
                    try (InputStream input = getContentResolver().openInputStream(uri)) { inbox.stage(input, budget, request==84?".restore":".zip"); }
                }
            } catch (Exception error) { showImportError(); }
            finally { importing.set(false); }
        }, "quoin-import").start();
    }
}
