import java.net.InetAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.security.Security;
import java.time.LocalTime;
import java.time.temporal.ChronoUnit;

/**
 * The "mobile app": a tiny Java client, so Java behaviour is shown from a real JVM.
 *   jclient get URL            one HTTPS request; on failure, print the whole exception chain
 *   jclient resolve NAME SECS  resolve NAME once a second, to show the JVM's own DNS cache
 */
public class Client {
    public static void main(String[] args) throws Exception {
        switch (args[0]) {
            case "get" -> get(args[1]);
            case "resolve" -> resolve(args[1], Integer.parseInt(args[2]));
            default -> { System.err.println("usage: jclient get URL | resolve NAME SECONDS"); System.exit(2); }
        }
    }

    static void get(String url) {
        HttpClient client = HttpClient.newHttpClient();
        try {
            HttpResponse<String> r = client.send(HttpRequest.newBuilder(URI.create(url)).build(),
                    HttpResponse.BodyHandlers.ofString());
            System.out.println("OK " + r.version() + " " + r.statusCode() + " " + r.body());
        } catch (Exception e) {
            System.out.println("FAILED: exception chain (outermost first)");
            int depth = 0;
            for (Throwable t = e; t != null; t = t.getCause(), depth++) {
                System.out.println("  ".repeat(depth) + (depth == 0 ? "" : "caused by: ")
                        + t.getClass().getName() + ": " + t.getMessage());
            }
            System.exit(1);
        }
    }

    static void resolve(String name, int seconds) throws Exception {
        System.out.println("networkaddress.cache.ttl (security property) = " + Security.getProperty("networkaddress.cache.ttl"));
        for (int i = 0; i < seconds; i++) {
            String ip;
            try { ip = InetAddress.getByName(name).getHostAddress(); } catch (Exception e) { ip = e.getClass().getSimpleName(); }
            System.out.println(LocalTime.now().truncatedTo(ChronoUnit.SECONDS) + "  " + name + " -> " + ip);
            Thread.sleep(1000);
        }
    }
}
