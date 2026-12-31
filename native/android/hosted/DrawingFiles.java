package org.moxi.host;

import java.io.File;
import java.io.IOException;
import java.util.Arrays;
import java.util.Comparator;

/** Private journal selection, shared by startup and the drawing picker. */
final class DrawingFiles {
    static final String EXT = ".journal";

    static File[] list(File directory) throws IOException {
        File[] files = directory.listFiles(file -> file.isFile() && file.getName().endsWith(EXT));
        if (files == null) throw new IOException("Cannot list drawings");
        Arrays.sort(files,Comparator.comparingLong(File::lastModified).reversed());
        return files;
    }

    static File open(File directory,String selected,boolean restore,boolean create) throws IOException {
        if (restore && selected != null) {
            File file = new File(directory,selected);
            if (file.isFile()) return file;
        }
        File[] files = list(directory);
        if (files.length != 0) return restore ? files[0] : null;
        return create ? fresh(directory) : null;
    }

    static File fresh(File directory) throws IOException {
        return File.createTempFile("drawing-",EXT,directory);
    }
}
