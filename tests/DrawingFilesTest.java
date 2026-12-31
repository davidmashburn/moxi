package org.moxi.host;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;

public class DrawingFilesTest {
    public static void main(String[] args) throws IOException {
        File dir = Files.createTempDirectory("drawing-files").toFile();
        try {
            for (boolean restore : new boolean[]{false,true}) {
                for (boolean create : new boolean[]{false,true}) {
                    File first = DrawingFiles.open(dir,null,restore,create);
                    assert (first != null) == create;
                    if (!create) first = DrawingFiles.fresh(dir);
                    File last = DrawingFiles.fresh(dir);
                    if (!first.setLastModified(1000)) throw new IOException("Cannot date journal");
                    assert first.equals(DrawingFiles.open(dir,first.getName(),restore,create)) == restore;
                    File fallback = DrawingFiles.open(dir,"missing",restore,create);
                    assert restore ? last.equals(fallback) : fallback == null;
                    assert DrawingFiles.list(dir).length == 2;
                    Files.delete(first.toPath());
                    Files.delete(last.toPath());
                }
            }
        } finally {
            for (File file : DrawingFiles.list(dir)) Files.delete(file.toPath());
            Files.delete(dir.toPath());
        }
        try {
            DrawingFiles.open(dir,null,true,true);
            throw new AssertionError("An unreadable directory is not an empty library");
        } catch (IOException expected) {}
    }
}
