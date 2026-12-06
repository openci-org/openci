import java.io.IOException;
import java.io.InputStream;
import java.math.BigInteger;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Properties;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Reads Gradle's Java properties and writes a private JDK launcher argument file. */
class GradleHeap {
    private static final BigInteger MAX_HEAP = BigInteger.valueOf(3L << 30);
    // Gradle accepts space-delimited JVM options with single or double quotes.
    private static final Pattern ARG = Pattern.compile("(?:[^\\s\"']+|\"[^\"]*\"|'[^']*')+");
    private static final Pattern INITIAL_HEAP =
        Pattern.compile("(-Xms|-XX:InitialHeapSize=|-XX:MinHeapSize=)([0-9]+)([kKmMgGtT]?)");

    public static void main(String[] args) throws IOException {
        Properties properties = new Properties();
        for (int i = 1; i < args.length; i++) {
            Path path = Path.of(args[i]);
            if (Files.isRegularFile(path)) {
                try (InputStream input = Files.newInputStream(path)) {
                    properties.load(input);
                }
            }
        }
        String original = properties.getProperty("org.gradle.jvmargs", "");
        // Gradle uses the last -Xmx, preserving quoted options and system properties.
        String options = original.isBlank() ? "-Xmx3g" : limitInitialHeap(original) + " -Xmx3g";
        String option = "-Dorg.gradle.jvmargs=" + options;
        String escaped = option.replace("\\", "\\\\").replace("\"", "\\\"")
            .replace("\r", "\\r").replace("\n", "\\n").replace("\t", "\\t");
        Files.writeString(Path.of(args[0]), "\"" + escaped + "\"\n");
    }

    private static String limitInitialHeap(String options) {
        StringBuilder result = new StringBuilder();
        Matcher tokens = ARG.matcher(options);
        while (tokens.find()) {
            Matcher size = INITIAL_HEAP.matcher(tokens.group().replace("\"", "").replace("'", ""));
            if (!size.matches()) continue;
            String unit = size.group(3);
            int power = unit.isEmpty() ? 0 : "kmgt".indexOf(Character.toLowerCase(unit.charAt(0))) + 1;
            if (new BigInteger(size.group(2)).shiftLeft(10 * power).compareTo(MAX_HEAP) > 0) {
                tokens.appendReplacement(result, size.group(1) + "3g");
            }
        }
        return tokens.appendTail(result).toString();
    }
}
