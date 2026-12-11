package example.pulse;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.zaxxer.hikari.HikariDataSource;
import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import javax.sql.DataSource;
import java.io.IOException;
import java.net.InetAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ThreadLocalRandom;

/**
 * The lab's payment API: one request = one database insert, one outbound partner call, one update.
 * Synthetic data only. Kept small on purpose; failure behaviour is driven by configuration and the lab's
 * switches, not by special code paths.
 *
 * /admin/* endpoints are lab-only operator tools (measurements, retry policy). The load balancer refuses
 * /admin from outside; they are reached from inside the network, as a real management interface would be.
 */
@SpringBootApplication
@RestController
public class PaymentApi {

    private static final Logger log = LoggerFactory.getLogger("payment");
    private static final ObjectMapper JSON = new ObjectMapper();
    private static final byte[] BLOB = new byte[2048 * 1024];
    static { Arrays.fill(BLOB, (byte) 'x'); }

    private final DataSource ds;
    private final URI partnerUrl;
    private final URI partnerHealth;
    private final Duration partnerTimeout;
    private final Duration connectTimeout;
    private final String servedBy;
    private volatile HttpClient partner;

    // Retry policy for the partner call. Default: one attempt, no retries. Changed at runtime by the lab.
    private volatile int retries = Integer.parseInt(env("PARTNER_RETRIES", "0"));
    private volatile long backoffMs = Long.parseLong(env("PARTNER_BACKOFF_MS", "0"));
    private volatile boolean jitter = Boolean.parseBoolean(env("PARTNER_JITTER", "false"));

    public PaymentApi(DataSource ds) throws Exception {
        this.ds = ds;
        this.partnerUrl = URI.create(env("PARTNER_URL", "https://api.partner.example/v1/charge"));
        this.partnerHealth = partnerUrl.resolve("/health");
        this.partnerTimeout = Duration.ofMillis(Long.parseLong(env("PARTNER_TIMEOUT_MS", "5000")));
        this.connectTimeout = Duration.ofMillis(Long.parseLong(env("PARTNER_CONNECT_TIMEOUT_MS", "2000")));
        this.partner = newPartnerClient();
        this.servedBy = InetAddress.getLocalHost().getHostName();
    }

    public static void main(String[] args) {
        SpringApplication.run(PaymentApi.class, args);
    }

    private static String env(String name, String fallback) {
        String v = System.getenv(name);
        return (v == null || v.isBlank()) ? fallback : v;
    }

    private HttpClient newPartnerClient() {
        return HttpClient.newBuilder().version(HttpClient.Version.HTTP_1_1).connectTimeout(connectTimeout).build();
    }

    @GetMapping("/health")
    public Map<String, String> health() {
        return Map.of("status", "ok", "served_by", servedBy);
    }

    /** A fixed-size payload, for comparing HTTP versions under packet loss. */
    @GetMapping("/v1/blob")
    public ResponseEntity<byte[]> blob(@RequestParam(defaultValue = "100") int kb) {
        int n = Math.max(1, Math.min(kb, 2048)) * 1024;
        return ResponseEntity.ok().header("Content-Type", "application/octet-stream")
                .header("Cache-Control", "no-store").body(Arrays.copyOf(BLOB, n));
    }

    @PostMapping("/v1/payments")
    public ResponseEntity<Map<String, Object>> pay(@RequestHeader("Idempotency-Key") String key,
                                                   @RequestBody Map<String, Object> body,
                                                   HttpServletRequest req) throws Exception {
        long amount = ((Number) body.get("amount_minor")).longValue();
        String currency = String.valueOf(body.get("currency"));
        String id = UUID.randomUUID().toString();

        // 1. Database insert. Pool acquisition is timed separately from the SQL itself.
        long a0 = System.nanoTime(), a1, q1;
        int inserted;
        try (Connection c = ds.getConnection()) {
            a1 = System.nanoTime();
            try (PreparedStatement ps = c.prepareStatement("""
                    INSERT INTO payments (id, idempotency_key, amount_minor, currency, status)
                    VALUES (?::uuid, ?, ?, ?, 'PENDING')
                    ON CONFLICT (idempotency_key) DO NOTHING""")) {
                ps.setString(1, id); ps.setString(2, key); ps.setLong(3, amount); ps.setString(4, currency);
                inserted = ps.executeUpdate();
            }
            q1 = System.nanoTime();
        }

        if (inserted == 0) { // this Idempotency-Key was seen before: never charge twice
            Map<String, Object> out = new LinkedHashMap<>();
            try (Connection c = ds.getConnection();
                 PreparedStatement ps = c.prepareStatement(
                         "SELECT id::text, status, partner_ref FROM payments WHERE idempotency_key = ?")) {
                ps.setString(1, key);
                try (ResultSet rs = ps.executeQuery()) {
                    rs.next();
                    out.put("id", rs.getString(1)); out.put("status", rs.getString(2)); out.put("partner_ref", rs.getString(3));
                }
            }
            out.put("replayed", true);
            out.put("served_by", servedBy);
            boolean inProgress = "PENDING".equals(out.get("status"));
            int code = inProgress ? 409 : 200;
            if (inProgress) out.put("detail", "a request with this Idempotency-Key is still in progress; retry later");
            log.info("pay key={} from={} xff={} xff_all={} replayed=true payment_status={} status={}", key,
                    req.getRemoteAddr(), req.getHeader("X-Forwarded-For"), xffAll(req), out.get("status"), code);
            return ResponseEntity.status(code).body(out);
        }

        // 2. The partner's name, through the JVM's own DNS cache (timed on its own).
        long d0 = System.nanoTime();
        InetAddress.getAllByName(partnerUrl.getHost());
        long d1 = System.nanoTime();

        // 3. The partner call, with the current retry policy.
        HttpRequest call = HttpRequest.newBuilder(partnerUrl)
                .timeout(partnerTimeout)
                .header("Content-Type", "application/json")
                .header("Idempotency-Key", key)
                .POST(HttpRequest.BodyPublishers.ofString(JSON.writeValueAsString(
                        Map.of("payment_id", id, "amount_minor", amount, "currency", currency))))
                .build();
        HttpResponse<String> resp = null;
        int attempt = 0;
        while (true) {
            attempt++;
            try {
                resp = partner.send(call, HttpResponse.BodyHandlers.ofString());
                if (resp.statusCode() < 500 || attempt > retries) break;
            } catch (IOException e) {
                if (attempt > retries) throw e;
            }
            long wait = backoffMs * (1L << (attempt - 1));                       // exponential backoff
            if (jitter) wait = ThreadLocalRandom.current().nextLong(wait + 1);   // "full jitter"
            log.info("partner retry key={} attempt={} wait_ms={} last_status={}", key, attempt, wait,
                    resp == null ? "error" : resp.statusCode());
            if (wait > 0) Thread.sleep(wait);
        }
        long p1 = System.nanoTime();

        boolean approved = resp.statusCode() == 200;
        JsonNode p = approved ? JSON.readTree(resp.body()) : null;
        String status = approved ? p.path("status").asText("unknown").toUpperCase() : "FAILED";
        String ref = approved ? p.path("partner_ref").asText(null) : null;

        // 4. Database update.
        try (Connection c = ds.getConnection();
             PreparedStatement ps = c.prepareStatement(
                     "UPDATE payments SET status = ?, partner_ref = ?, updated_at = now() WHERE id = ?::uuid")) {
            ps.setString(1, status); ps.setString(2, ref); ps.setString(3, id);
            ps.executeUpdate();
        }
        long u1 = System.nanoTime();

        int code = approved ? 201 : 502;
        log.info("pay id={} key={} from={} xff={} xff_all={} pool_acquire_ms={} db_insert_ms={} partner_dns_ms={} "
                        + "partner_ms={} partner_attempts={} partner_status={} db_update_ms={} status={}",
                id, key, req.getRemoteAddr(), req.getHeader("X-Forwarded-For"), xffAll(req),
                ms(a1 - a0), ms(q1 - a1), ms(d1 - d0), ms(p1 - d1), attempt, resp.statusCode(), ms(u1 - p1), code);

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("id", id);
        out.put("status", status);
        out.put("partner_ref", ref);
        out.put("served_by", servedBy);
        return ResponseEntity.status(code).body(out);
    }

    // ---------------------------------------------------------------- lab-only operator endpoints

    /**
     * Isolated timings on a warm JVM, each repeated n times:
     *  pool_acquire        borrow an already-open connection from the HikariCP pool
     *  db_new_connection   open a brand-new database connection (TCP + PostgreSQL authentication), outside the pool
     *  partner_reused      a partner request on the pooled (kept-alive) connection
     *  partner_new         a partner request on a brand-new connection (TCP + TLS handshake + request)
     */
    @PostMapping("/admin/measure")
    public Map<String, Object> measure(@RequestParam(defaultValue = "10") int n) throws Exception {
        Map<String, Object> out = new LinkedHashMap<>();
        List<Double> acquire = new ArrayList<>(), newDb = new ArrayList<>(), reused = new ArrayList<>(), fresh = new ArrayList<>();
        HttpRequest health = HttpRequest.newBuilder(partnerHealth).timeout(partnerTimeout).build();
        partner.send(health, HttpResponse.BodyHandlers.discarding());              // make sure one is pooled
        for (int i = 0; i < n; i++) {
            long t0 = System.nanoTime();
            try (Connection c = ds.getConnection()) { acquire.add(msd(System.nanoTime() - t0)); }
            t0 = System.nanoTime();
            try (Connection c = DriverManager.getConnection(env("DB_URL", ""), env("DB_USER", ""), env("DB_PASSWORD", ""))) {
                newDb.add(msd(System.nanoTime() - t0));
            }
            t0 = System.nanoTime();
            partner.send(health, HttpResponse.BodyHandlers.discarding());
            reused.add(msd(System.nanoTime() - t0));
            HttpClient one = newPartnerClient();
            t0 = System.nanoTime();
            one.send(health, HttpResponse.BodyHandlers.discarding());
            fresh.add(msd(System.nanoTime() - t0));
            one.close();
        }
        out.put("served_by", servedBy);
        out.put("n", n);
        out.put("pool_acquire_ms", acquire);
        out.put("db_new_connection_ms", newDb);
        out.put("partner_reused_ms", reused);
        out.put("partner_new_connection_ms", fresh);
        return out;
    }

    @PostMapping("/admin/retry-policy")
    public Map<String, Object> retryPolicy(@RequestParam int retries, @RequestParam(name = "backoff_ms") long backoff,
                                           @RequestParam boolean jitter) {
        this.retries = retries; this.backoffMs = backoff; this.jitter = jitter;
        log.info("retry policy set: retries={} backoff_ms={} jitter={}", retries, backoff, jitter);
        return Map.of("retries", retries, "backoff_ms", backoff, "jitter", jitter, "served_by", servedBy);
    }

    @GetMapping("/admin/pool")
    public Map<String, Object> pool() {
        var mx = ((HikariDataSource) ds).getHikariPoolMXBean();
        return Map.of("total", mx.getTotalConnections(), "active", mx.getActiveConnections(),
                "idle", mx.getIdleConnections(), "waiting", mx.getThreadsAwaitingConnection(), "served_by", servedBy);
    }

    /** Every X-Forwarded-For header line, in order. getHeader() returns only the first one. */
    private static String xffAll(HttpServletRequest req) {
        return "[" + String.join(" | ", Collections.list(req.getHeaders("X-Forwarded-For"))) + "]";
    }

    private static String ms(long nanos) {
        return String.format("%.2f", nanos / 1_000_000.0);
    }

    private static double msd(long nanos) {
        return Math.round(nanos / 10_000.0) / 100.0;
    }
}
