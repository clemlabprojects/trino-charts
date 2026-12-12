import java.nio.file.Files;
import java.nio.file.Paths;
import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.Statement;

/** Runs one SQL file against PostgreSQL in a single transaction: PolarisJdbcSqlRunner <sqlFile>. */
public class PolarisJdbcSqlRunner {
  public static void main(String[] args) throws Exception {
    String url = System.getenv("QUARKUS_DATASOURCE_JDBC_URL");
    String user = System.getenv("QUARKUS_DATASOURCE_USERNAME");
    String password = System.getenv("QUARKUS_DATASOURCE_PASSWORD");
    String sql = Files.readString(Paths.get(args[0]));
    Class.forName("org.postgresql.Driver");
    try (Connection conn = DriverManager.getConnection(url, user, password);
        Statement stmt = conn.createStatement()) {
      conn.setAutoCommit(false);
      stmt.execute(sql);
      conn.commit();
    }
  }
}
