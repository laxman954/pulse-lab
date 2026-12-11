package example.pulse;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import jakarta.servlet.http.HttpServletRequest;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.http.ResponseEntity;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RestController;

import java.net.InetAddress;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * The lab's payment API: one request = one database insert, one outbound partner call, one update.
 * Synthetic data only. Kept small on purpose; failure behaviour is driven by configuration, not code paths.
 */
@SpringBootApplication
@RestController
public class PaymentApi {

    private static final Logger log = LoggerFactory.getLogger("payment");
    private static final ObjectMapper JSON = new ObjectMapper();

    private final JdbcTemplate db;
    private final HttpClient partner;
    private final URI partnerUrl;
    private final Duration partnerTimeout;
    private final String servedBy;

    public PaymentApi(JdbcTemplate db) throws Exception {
        this.db = db;
        this.partnerUrl = URI.create(env("PARTNER_URL", "https://api.partner.example/v1/charge"));
        this.partnerTimeout = Duration.ofMillis(Long.parseLong(env("PARTNER_TIMEOUT_MS", "5000")));
        this.partner = HttpClient.newBuilder()
                .version(HttpClient.Version.HTTP_1_1)
                .connectTimeout(Duration.ofMillis(Long.parseLong(env("PARTNER_CONNECT_TIMEOUT_MS", "2000"))))
                .build();
        this.servedBy = InetAddress.getLocalHost().getHostName();
    }

    public static void main(String[] args) {
        SpringApplication.run(PaymentApi.class, args);
    }

    private static String env(String name, String fallback) {
        String v = System.getenv(name);
        return (v == null || v.isBlank()) ? fallback : v;
    }

    @GetMapping("/health")
    public Map<String, String> health() {
        return Map.of("status", "ok", "served_by", servedBy);
    }

    @PostMapping("/v1/payments")
    public ResponseEntity<Map<String, Object>> pay(@RequestHeader("Idempotency-Key") String key,
                                                   @RequestBody Map<String, Object> body,
                                                   HttpServletRequest req) throws Exception {
        long amount = ((Number) body.get("amount_minor")).longValue();
        String currency = String.valueOf(body.get("currency"));
        String id = UUID.randomUUID().toString();

        long t0 = System.nanoTime();
        int inserted = db.update("""
                INSERT INTO payments (id, idempotency_key, amount_minor, currency, status)
                VALUES (?::uuid, ?, ?, ?, 'PENDING')
                ON CONFLICT (idempotency_key) DO NOTHING""", id, key, amount, currency);
        long t1 = System.nanoTime();

        if (inserted == 0) { // same Idempotency-Key seen before: return the original result, charge nothing
            List<Map<String, Object>> rows = db.queryForList(
                    "SELECT id::text AS id, status, partner_ref FROM payments WHERE idempotency_key = ?", key);
            Map<String, Object> out = new LinkedHashMap<>(rows.get(0));
            out.put("replayed", true);
            out.put("served_by", servedBy);
            log.info("pay key={} from={} xff={} xff_all={} replayed=true status=200", key, req.getRemoteAddr(),
                    req.getHeader("X-Forwarded-For"), xffAll(req));
            return ResponseEntity.ok(out);
        }

        HttpRequest call = HttpRequest.newBuilder(partnerUrl)
                .timeout(partnerTimeout)
                .header("Content-Type", "application/json")
                .header("Idempotency-Key", key)
                .POST(HttpRequest.BodyPublishers.ofString(JSON.writeValueAsString(
                        Map.of("payment_id", id, "amount_minor", amount, "currency", currency))))
                .build();
        HttpResponse<String> resp = partner.send(call, HttpResponse.BodyHandlers.ofString());
        long t2 = System.nanoTime();

        JsonNode p = JSON.readTree(resp.body());
        String status = resp.statusCode() == 200 ? p.path("status").asText("unknown").toUpperCase() : "FAILED";
        String ref = p.path("partner_ref").asText(null);
        db.update("UPDATE payments SET status = ?, partner_ref = ?, updated_at = now() WHERE id = ?::uuid",
                status, ref, id);
        long t3 = System.nanoTime();

        log.info("pay id={} key={} from={} xff={} xff_all={} db_insert_ms={} partner_ms={} partner_status={} db_update_ms={} status=201",
                id, key, req.getRemoteAddr(), req.getHeader("X-Forwarded-For"), xffAll(req),
                ms(t1 - t0), ms(t2 - t1), resp.statusCode(), ms(t3 - t2));

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("id", id);
        out.put("status", status);
        out.put("partner_ref", ref);
        out.put("served_by", servedBy);
        return ResponseEntity.status(201).body(out);
    }

    /** Every X-Forwarded-For header line, in order. getHeader() returns only the first one. */
    private static String xffAll(HttpServletRequest req) {
        return "[" + String.join(" | ", java.util.Collections.list(req.getHeaders("X-Forwarded-For"))) + "]";
    }

    private static long ms(long nanos) {
        return Math.round(nanos / 1_000_000.0);
    }
}
