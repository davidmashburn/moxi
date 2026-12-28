package org.moxi.host;

import android.util.Xml;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.regex.*;
import org.xmlpull.v1.XmlPullParser;

/** Streaming XML front end. The portable receiver validates path data and builds the document. */
final class Svg {
    private static native boolean page(long context,double width,double height);
    private static native boolean path(long context,byte[] d,int rgba,boolean solid,double width);
    private static final Pattern RGB = Pattern.compile(
        "rgb\\(\\s*(\\d+)\\s*,\\s*(\\d+)\\s*,\\s*(\\d+)\\s*\\)",Pattern.CASE_INSENSITIVE);
    private static String attr(XmlPullParser p,String key,String fallback) {
        String v = p.getAttributeValue(null,key);
        return v == null ? fallback : v;
    }
    private static boolean allowed(XmlPullParser p,String names) {
        for (int i=0;i<p.getAttributeCount();i++)
            if (!names.contains(" "+p.getAttributeName(i)+" ")) return false;
        return true;
    }
    private static double number(String s) {
        double v = Double.parseDouble(s);
        if (!Double.isFinite(v)) throw new IllegalArgumentException();
        return v;
    }
    private static boolean root(XmlPullParser p,long context) {
        if (!allowed(p," xmlns width height viewBox id version ")) return false;
        String box = attr(p,"viewBox",null);
        String[] v = box == null ? null : box.trim().split("[,\\s]+");
        if (v != null && (v.length != 4 || number(v[0]) != 0 || number(v[1]) != 0)) return false;
        double w = number(attr(p,"width",v == null ? "" : v[2]).replaceFirst("px$",""));
        double h = number(attr(p,"height",v == null ? "" : v[3]).replaceFirst("px$",""));
        return (v == null || (w == number(v[2]) && h == number(v[3]))) && page(context,w,h);
    }
    private static int rgb(String paint) {
        Matcher m = RGB.matcher(paint);
        if (m.matches()) {
            int result = 0;
            for (int i=1;i<=3;i++) {
                int c = Integer.parseInt(m.group(i));
                if (c > 255) throw new IllegalArgumentException();
                result = result*256+c;
            }
            return result;
        }
        if (paint.matches("#[0-9A-Fa-f]{3}")) paint = paint.replaceAll("([0-9A-Fa-f])","$1$1");
        if (!paint.matches("#[0-9A-Fa-f]{6}")) throw new IllegalArgumentException();
        return Integer.parseInt(paint.substring(1),16);
    }
    private static boolean element(XmlPullParser p,long context) {
        if (!allowed(p," id d fill stroke stroke-width fill-rule stroke-linecap stroke-linejoin opacity fill-opacity stroke-opacity ") ||
            !attr(p,"fill-rule","nonzero").equals("nonzero")) return false;
        String fill = attr(p,"fill","#000"), stroke = attr(p,"stroke","none");
        boolean solid = !fill.equals("none");
        if (solid != stroke.equals("none")) return false;
        if (!solid && (!attr(p,"stroke-linecap","").equals("round") ||
                       !attr(p,"stroke-linejoin","").equals("round"))) return false;
        double opacity = number(attr(p,"opacity","1"));
        double alpha = number(attr(p,solid ? "fill-opacity" : "stroke-opacity","1"));
        if (opacity < 0 || opacity > 1 || alpha < 0 || alpha > 1) return false;
        int rgba = rgb(solid ? fill : stroke)*256 + (int)Math.round(255*alpha*opacity);
        String data = attr(p,"d","");
        return data.length() <= 4*1024*1024 &&
            path(context,data.getBytes(StandardCharsets.UTF_8),rgba,solid,number(attr(p,"stroke-width","1")));
    }
    static boolean parse(String file,long context) {
        try (InputStream in = new BufferedInputStream(new FileInputStream(file))) {
            XmlPullParser p = Xml.newPullParser();
            p.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES,false);
            p.setFeature(XmlPullParser.FEATURE_PROCESS_DOCDECL,false);
            p.setInput(in,"UTF-8");
            boolean seen = false, group = false;
            for (int event=p.nextToken();event!=XmlPullParser.END_DOCUMENT;event=p.nextToken()) {
                if (event == XmlPullParser.DOCDECL || event == XmlPullParser.ENTITY_REF ||
                    event == XmlPullParser.PROCESSING_INSTRUCTION) return false;
                if (event == XmlPullParser.END_TAG && p.getDepth() == 2) group = false;
                if (event != XmlPullParser.START_TAG) continue;
                int depth = p.getDepth();
                String name = p.getName();
                if (depth == 1) {
                    if (seen || !name.equals("svg") || !root(p,context)) return false;
                    seen = true;
                } else if (depth == 2 && name.equals("g")) {
                    if (!allowed(p," id opacity xmlns:inkscape inkscape:groupmode inkscape:label ") ||
                        number(attr(p,"opacity","1")) != 1) return false;
                    group = true;
                } else if (depth != (group ? 3 : 2) || !name.equals("path") || !element(p,context)) return false;
            }
            return seen;
        } catch (Exception | OutOfMemoryError invalid) { return false; }
    }
}
