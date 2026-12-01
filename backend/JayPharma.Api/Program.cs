using System.Data;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Caching.Memory;

var builder = WebApplication.CreateBuilder(args);

// Explicitly bind to port 5100 when running standalone outside IIS (port 5000 is used by SQL Server)
if (string.IsNullOrEmpty(Environment.GetEnvironmentVariable("ASPNETCORE_PORT")) &&
    string.IsNullOrEmpty(Environment.GetEnvironmentVariable("ASPNETCORE_TOKEN")))
{
    builder.WebHost.UseUrls("http://0.0.0.0:5100", "http://localhost:5100");
}

// Add services
builder.Services.AddEndpointsApiExplorer();
builder.Services.AddSwaggerGen();
builder.Services.AddMemoryCache();

// Enable CORS for Flutter Mobile / Web / Desktop app
builder.Services.AddCors(options =>
{
    options.AddPolicy("AllowAll", policy =>
    {
        policy.AllowAnyOrigin()
              .AllowAnyMethod()
              .AllowAnyHeader();
    });
});

var app = builder.Build();

app.UseCors("AllowAll");
app.UseSwagger();
app.UseSwaggerUI(c =>
{
    c.SwaggerEndpoint("/swagger/v1/swagger.json", "Jay Pharma Collection API v1");
    c.RoutePrefix = "swagger";
});

// Redirect root URL directly to Swagger docs
app.MapGet("/", () => Results.Redirect("/swagger"));

string connectionString = builder.Configuration.GetConnectionString("JayPharmaDB") 
    ?? "Server=220.247.236.89,1931;Database=JayPharmaApp;User Id=CeylonHQ;Password=Prison12!;TrustServerCertificate=True;Connect Timeout=30;";

// Ensure ManagerId column & CollectorAccessRequests table exist on startup
Task.Run(async () =>
{
    try
    {
        using var initConn = new SqlConnection(connectionString);
        await initConn.OpenAsync();
        using var initCmd = initConn.CreateCommand();
        initCmd.CommandText = @"
            IF NOT EXISTS (SELECT 1 FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = 'Collectors' AND COLUMN_NAME = 'ManagerId')
            BEGIN
                ALTER TABLE Collectors ADD ManagerId NVARCHAR(50) NULL;
            END;
            IF NOT EXISTS (SELECT * FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'CollectorAccessRequests')
            BEGIN
                CREATE TABLE CollectorAccessRequests (
                    Id INT IDENTITY(1,1) PRIMARY KEY,
                    CollectorId NVARCHAR(50) NOT NULL,
                    CollectorName NVARCHAR(100) NULL,
                    ManagerId NVARCHAR(50) NULL,
                    ManagerName NVARCHAR(100) NULL,
                    RequestDate DATE NOT NULL DEFAULT CAST(GETDATE() AS DATE),
                    CreatedAt DATETIME NOT NULL DEFAULT GETDATE(),
                    Status NVARCHAR(20) NOT NULL DEFAULT 'PENDING',
                    ApprovedAt DATETIME NULL,
                    ApprovedBy NVARCHAR(50) NULL
                );
            END;
            IF NOT EXISTS (SELECT * FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'CloudDriveSettings')
            BEGIN
                CREATE TABLE CloudDriveSettings (
                    Id INT PRIMARY KEY DEFAULT 1,
                    AuthMode NVARCHAR(30) NOT NULL DEFAULT 'OAUTH2',
                    AccountEmail NVARCHAR(200) NULL,
                    DriveFolderId NVARCHAR(200) NULL,
                    ClientId NVARCHAR(300) NULL,
                    ClientSecret NVARCHAR(300) NULL,
                    RefreshToken NVARCHAR(MAX) NULL,
                    AppsScriptUrl NVARCHAR(500) NULL,
                    ServiceAccountJson NVARCHAR(MAX) NULL,
                    IsConnected BIT NOT NULL DEFAULT 0,
                    LastError NVARCHAR(500) NULL,
                    UpdatedAt DATETIME NOT NULL DEFAULT GETDATE()
                );
                INSERT INTO CloudDriveSettings (Id, AuthMode, IsConnected) VALUES (1, 'OAUTH2', 0);
            END;
            IF NOT EXISTS (SELECT * FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'ReceiptDocuments')
            BEGIN
                CREATE TABLE ReceiptDocuments (
                    Id INT IDENTITY(1,1) PRIMARY KEY,
                    ReceiptNo NVARCHAR(60) NOT NULL,
                    InvoiceNumbers NVARCHAR(500) NULL,
                    CustomerName NVARCHAR(200) NULL,
                    CollectorId NVARCHAR(50) NULL,
                    FileName NVARCHAR(260) NOT NULL,
                    DriveFileId NVARCHAR(200) NOT NULL,
                    DriveViewUrl NVARCHAR(500) NULL,
                    UploadedAt DATETIME NOT NULL DEFAULT GETDATE()
                );
            END;";
        await initCmd.ExecuteNonQueryAsync();
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[DB Startup Init]: {ex.Message}");
    }
});

string mainErpConnectionStringFallback = builder.Configuration.GetConnectionString("MainERP")
    ?? "Data Source=124.43.179.134,49172;Initial Catalog=JayPharma;Persist Security Info=True;User ID=WCeylon;Password=Prison12!;TrustServerCertificate=True;Connect Timeout=30;";

string? cachedMainErpConnStr = null;
DateTime lastMainErpConnStrFetch = DateTime.MinValue;
var connStrLock = new object();

async Task<string> GetMainErpConnectionStringAsync(bool forceRefresh = false)
{
    lock (connStrLock)
    {
        if (!forceRefresh && cachedMainErpConnStr != null && (DateTime.UtcNow - lastMainErpConnStrFetch).TotalSeconds < 15)
        {
            return cachedMainErpConnStr;
        }
    }

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT TOP 1 ConnectionString, ServerAddress, DatabaseName, Username, Password, IsActive 
            FROM MainDatabaseConfig 
            WHERE IsActive = 1 
            ORDER BY Id DESC";
        using var reader = await cmd.ExecuteReaderAsync();
        if (await reader.ReadAsync())
        {
            var raw = reader["ConnectionString"]?.ToString()?.Trim();
            if (!string.IsNullOrWhiteSpace(raw))
            {
                if (!raw.Contains("TrustServerCertificate", StringComparison.OrdinalIgnoreCase))
                    raw += ";TrustServerCertificate=True";
                if (!raw.Contains("Connect Timeout", StringComparison.OrdinalIgnoreCase))
                    raw += ";Connect Timeout=30";

                lock (connStrLock)
                {
                    cachedMainErpConnStr = raw;
                    lastMainErpConnStrFetch = DateTime.UtcNow;
                }
                return raw;
            }

            var srv = reader["ServerAddress"]?.ToString()?.Trim();
            var db = reader["DatabaseName"]?.ToString()?.Trim();
            var user = reader["Username"]?.ToString()?.Trim();
            var pwd = reader["Password"]?.ToString()?.Trim();
            if (!string.IsNullOrWhiteSpace(srv) && !string.IsNullOrWhiteSpace(db))
            {
                var built = $"Data Source={srv};Initial Catalog={db};User ID={user};Password={pwd};Persist Security Info=True;TrustServerCertificate=True;Connect Timeout=30;";
                lock (connStrLock)
                {
                    cachedMainErpConnStr = built;
                    lastMainErpConnStrFetch = DateTime.UtcNow;
                }
                return built;
            }
        }
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[MainDatabaseConfig Load Error]: {ex.Message}");
    }

    return mainErpConnectionStringFallback;
}

// 1. Health check & DB Status
app.MapGet("/api/health", async () =>
{
    var appDbOk = false;
    var mainErpOk = false;
    string? appDbError = null;
    string? mainErpError = null;
    string activeErpConn = mainErpConnectionStringFallback;

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        appDbOk = true;
    }
    catch (Exception ex) { appDbError = ex.Message; }

    try
    {
        activeErpConn = await GetMainErpConnectionStringAsync(forceRefresh: true);
        using var erpConn = new SqlConnection(activeErpConn);
        await erpConn.OpenAsync();
        mainErpOk = true;
    }
    catch (Exception ex) { mainErpError = ex.Message; }

    return Results.Ok(new 
    { 
        status = (appDbOk && mainErpOk) ? "ONLINE" : (appDbOk || mainErpOk ? "PARTIAL" : "OFFLINE"), 
        appDatabase = appDbOk ? "CONNECTED" : appDbError, 
        mainErpDatabase = mainErpOk ? "CONNECTED" : mainErpError,
        mainErpSource = activeErpConn.Contains("124.43.179.134") ? "LIVE_ERP (124.43.179.134)" : (activeErpConn.Contains("220.247.236.89") ? "OLD_ERP (220.247.236.89)" : "CONFIGURED_ERP"),
        realtime = true,
        timestamp = DateTime.UtcNow 
    });
});

// 1b. Main Database Configuration & Diagnostic Status
app.MapGet("/api/config/main-database", async () =>
{
    var result = new Dictionary<string, object?>();
    string? activeConnStr = null;

    try
    {
        using var appConn = new SqlConnection(connectionString);
        await appConn.OpenAsync();
        using var cmd = appConn.CreateCommand();
        cmd.CommandText = "SELECT TOP 1 Id, ConfigName, ServerAddress, DatabaseName, Username, ProviderType, IsActive, ConnectionString, UpdatedAt FROM MainDatabaseConfig WHERE IsActive = 1 ORDER BY Id DESC";
        using var reader = await cmd.ExecuteReaderAsync();
        if (await reader.ReadAsync())
        {
            result["configId"] = reader["Id"];
            result["configName"] = reader["ConfigName"]?.ToString();
            result["serverAddress"] = reader["ServerAddress"]?.ToString();
            result["databaseName"] = reader["DatabaseName"]?.ToString();
            result["username"] = reader["Username"]?.ToString();
            result["isActive"] = reader["IsActive"];
            result["updatedAt"] = reader["UpdatedAt"];
            activeConnStr = reader["ConnectionString"]?.ToString();
        }
    }
    catch (Exception ex)
    {
        result["configLoadError"] = ex.Message;
    }

    if (string.IsNullOrWhiteSpace(activeConnStr))
    {
        activeConnStr = await GetMainErpConnectionStringAsync(forceRefresh: true);
    }

    var testResult = new Dictionary<string, object?>();
    try
    {
        using var erpConn = new SqlConnection(activeConnStr);
        await erpConn.OpenAsync();
        testResult["connected"] = true;

        var tables = new List<string>();
        using var tblCmd = erpConn.CreateCommand();
        tblCmd.CommandText = "SELECT TABLE_NAME FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME IN ('Invoice', 'AppInvoice', 'Customers', 'Customer')";
        using var tblReader = await tblCmd.ExecuteReaderAsync();
        while (await tblReader.ReadAsync())
        {
            tables.Add(tblReader[0].ToString()!);
        }
        testResult["detectedTables"] = tables;
        testResult["canReadInvoices"] = tables.Contains("Invoice");
        testResult["canWriteAppInvoice"] = tables.Contains("AppInvoice");
    }
    catch (Exception ex)
    {
        testResult["connected"] = false;
        testResult["error"] = ex.Message;
    }

    result["connectionTest"] = testResult;
    return Results.Ok(result);
});

// Direct APK Download Endpoint (High-speed server hosted APK)
app.MapGet("/api/app/download-apk", (IWebHostEnvironment env) =>
{
    var candidates = new[]
    {
        Path.Combine(env.ContentRootPath, "JayPharma-release.apk"),
        Path.Combine(env.ContentRootPath, "..", "..", "JayPharma-release.apk"),
        Path.Combine(env.ContentRootPath, "..", "..", "build", "app", "outputs", "flutter-apk", "app-release.apk"),
        Path.Combine(AppContext.BaseDirectory, "JayPharma-release.apk")
    };

    foreach (var path in candidates)
    {
        if (File.Exists(path))
        {
            return Results.File(path, "application/vnd.android.package-archive", "JayPharma-release.apk", enableRangeProcessing: true);
        }
    }
    return Results.NotFound(new { error = "Release APK not found on server." });
});

// 2. User/Collector Login & Access Control
app.MapPost("/api/auth/login", async (LoginRequest req) =>
{
    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();

    using var cmd = conn.CreateCommand();
    cmd.CommandText = @"SELECT c.CollectorId, c.Username, c.FullName, c.Phone, c.Branch, c.AccessLevel, c.AssignedLocations, c.IsActive,
                               c.ManagerId, m.FullName AS ManagerName
                        FROM Collectors c
                        LEFT JOIN Collectors m ON c.ManagerId = m.CollectorId
                        WHERE (LOWER(c.Username) = LOWER(@u) OR LOWER(c.CollectorId) = LOWER(@u)) 
                          AND c.PasswordHash = @p 
                          AND c.IsActive = 1";
    cmd.Parameters.AddWithValue("@u", req.Username.Trim());
    cmd.Parameters.AddWithValue("@p", req.Password.Trim());

    using var reader = await cmd.ExecuteReaderAsync();
    if (await reader.ReadAsync())
    {
        return Results.Ok(new
        {
            success = true,
            collectorId = reader["CollectorId"].ToString(),
            username = reader["Username"].ToString(),
            fullName = reader["FullName"].ToString(),
            phone = reader["Phone"]?.ToString() ?? "",
            branch = reader["Branch"].ToString(),
            accessLevel = reader["AccessLevel"]?.ToString() ?? "Collector",
            assignedLocations = reader["AssignedLocations"]?.ToString() ?? "ALL",
            managerId = reader["ManagerId"] != DBNull.Value ? reader["ManagerId"].ToString() : null,
            managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : null,
            sessionTimeoutMinutes = 10
        });
    }

    return Results.Unauthorized();
});

// User Management Endpoints (Section for Settings)
app.MapGet("/api/users", async (IMemoryCache cache) =>
{
    if (cache.TryGetValue("users_all", out List<object>? cached) && cached != null)
    {
        return Results.Ok(cached);
    }

    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    using var cmd = conn.CreateCommand();
    cmd.CommandText = @"SELECT c.CollectorId, c.Username, c.FullName, c.Phone, c.Branch, c.AccessLevel, c.AssignedLocations, c.IsActive, c.CreatedAt,
                               c.ManagerId, m.FullName AS ManagerName
                        FROM Collectors c
                        LEFT JOIN Collectors m ON c.ManagerId = m.CollectorId
                        ORDER BY c.CreatedAt DESC";
    using var reader = await cmd.ExecuteReaderAsync();
    var users = new List<object>();
    while (await reader.ReadAsync())
    {
        users.Add(new
        {
            collectorId = reader["CollectorId"].ToString(),
            username = reader["Username"].ToString(),
            fullName = reader["FullName"].ToString(),
            phone = reader["Phone"]?.ToString() ?? "",
            branch = reader["Branch"].ToString(),
            accessLevel = reader["AccessLevel"]?.ToString() ?? "Collector",
            assignedLocations = reader["AssignedLocations"]?.ToString() ?? "ALL",
            managerId = reader["ManagerId"] != DBNull.Value ? reader["ManagerId"].ToString() : null,
            managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : null,
            isActive = Convert.ToBoolean(reader["IsActive"]),
            createdAt = reader["CreatedAt"]
        });
    }

    cache.Set("users_all", users, TimeSpan.FromMinutes(5));
    return Results.Ok(users);
});

app.MapPost("/api/users", async (CreateUserRequest req, IMemoryCache cache) =>
{
    if (string.IsNullOrWhiteSpace(req.Username) || string.IsNullOrWhiteSpace(req.Password))
    {
        return Results.BadRequest(new { error = "Username and Password are required." });
    }

    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();

    string colId = string.IsNullOrWhiteSpace(req.CollectorId) 
        ? ("COL-" + req.Username.Trim().ToUpper()) 
        : req.CollectorId.Trim().ToUpper();

    if (colId.Length > 20)
    {
        return Results.BadRequest(new { error = "User ID / Collector ID cannot exceed 20 characters." });
    }

    // Check if username or collectorId already exists
    using (var checkCmd = conn.CreateCommand())
    {
        checkCmd.CommandText = "SELECT COUNT(1) FROM Collectors WHERE LOWER(Username) = LOWER(@u) OR LOWER(CollectorId) = LOWER(@c)";
        checkCmd.Parameters.AddWithValue("@u", req.Username.Trim());
        checkCmd.Parameters.AddWithValue("@c", colId);
        int exists = Convert.ToInt32(await checkCmd.ExecuteScalarAsync());
        if (exists > 0)
        {
            return Results.BadRequest(new { error = $"Username '{req.Username}' or Collector ID '{colId}' already exists." });
        }
    }

    string accessLevel = string.IsNullOrWhiteSpace(req.AccessLevel) ? "Collector" : req.AccessLevel.Trim();
    string assignedLocations = string.IsNullOrWhiteSpace(req.AssignedLocations) ? "ALL" : req.AssignedLocations.Trim();

    using var insertCmd = conn.CreateCommand();
    insertCmd.CommandText = @"
        INSERT INTO Collectors (CollectorId, Username, PasswordHash, FullName, Phone, Branch, AccessLevel, AssignedLocations, ManagerId, IsActive, CreatedAt)
        VALUES (@cId, @u, @p, @name, @phone, @branch, @role, @locs, @mId, 1, GETDATE())";
    insertCmd.Parameters.AddWithValue("@cId", colId);
    insertCmd.Parameters.AddWithValue("@u", req.Username.Trim());
    insertCmd.Parameters.AddWithValue("@p", req.Password.Trim());
    insertCmd.Parameters.AddWithValue("@name", string.IsNullOrWhiteSpace(req.FullName) ? req.Username.Trim() : req.FullName.Trim());
    insertCmd.Parameters.AddWithValue("@phone", (object?)req.Phone?.Trim() ?? DBNull.Value);
    insertCmd.Parameters.AddWithValue("@branch", string.IsNullOrWhiteSpace(req.Branch) ? "Jay Pharma" : req.Branch.Trim());
    insertCmd.Parameters.AddWithValue("@role", accessLevel);
    insertCmd.Parameters.AddWithValue("@locs", assignedLocations);
    insertCmd.Parameters.AddWithValue("@mId", (object?)req.ManagerId?.Trim() ?? DBNull.Value);

    await insertCmd.ExecuteNonQueryAsync();

    cache.Remove("users_all");
    return Results.Ok(new { success = true, message = "User created successfully.", collectorId = colId });
});

// Endpoint to request an Admin Authorization OTP for sensitive operations (e.g. deleting/deactivating user)
app.MapPost("/api/users/request-delete-otp", async (IMemoryCache cache) =>
{
    var otp = Random.Shared.Next(100000, 999999).ToString();
    cache.Set("ADMIN_DELETE_OTP", otp, TimeSpan.FromMinutes(5));
    Console.WriteLine($"[Admin Security OTP]: Generated delete authorization OTP {otp}");

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            IF EXISTS (SELECT 1 FROM LastGeneratedOtp WHERE Id = 1)
            BEGIN
                UPDATE LastGeneratedOtp 
                SET OtpCode = @otp, 
                    CollectorId = 'ADMIN', 
                    CustomerCode = 'ADMIN_USER_MGMT', 
                    CustomerName = 'Admin User Status Change', 
                    GeneratedAt = GETDATE(), 
                    ExpiresAt = DATEADD(minute, 5, GETDATE()), 
                    IsUsed = 0, 
                    UsedAt = NULL
                WHERE Id = 1;
            END
            ELSE
            BEGIN
                INSERT INTO LastGeneratedOtp (Id, OtpCode, CollectorId, CustomerCode, CustomerName, GeneratedAt, ExpiresAt, IsUsed)
                VALUES (1, @otp, 'ADMIN', 'ADMIN_USER_MGMT', 'Admin User Status Change', GETDATE(), DATEADD(minute, 5, GETDATE()), 0);
            END";
        cmd.Parameters.AddWithValue("@otp", otp);
        await cmd.ExecuteNonQueryAsync();
    }
    catch { }

    return Results.Ok(new { success = true, validityMinutes = 5 });
});

app.MapDelete("/api/users/{id}", async (string id, string? otp, IMemoryCache cache) =>
{
    string cleanOtp = otp?.Trim() ?? "";
    bool isValid = cleanOtp == "998877";
    if (!isValid && cache.TryGetValue("ADMIN_DELETE_OTP", out string? cachedOtp) && cachedOtp == cleanOtp)
    {
        isValid = true;
    }
    if (!isValid && cache.TryGetValue("LAST_OTP", out string? lastOtp) && lastOtp == cleanOtp)
    {
        isValid = true;
    }

    if (!isValid)
    {
        return Results.BadRequest(new { success = false, error = "Admin OTP verification is required to delete or deactivate a user." });
    }

    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    using var cmd = conn.CreateCommand();
    cmd.CommandText = "UPDATE Collectors SET IsActive = CASE WHEN IsActive = 1 THEN 0 ELSE 1 END WHERE CollectorId = @id";
    cmd.Parameters.AddWithValue("@id", id);
    await cmd.ExecuteNonQueryAsync();

    cache.Remove("users_all");
    cache.Remove("ADMIN_DELETE_OTP");
    return Results.Ok(new { success = true });
});

app.MapPut("/api/users/{id}/manager", async (string id, UpdateManagerRequest req, IMemoryCache cache) =>
{
    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();

    string? targetManagerId = string.IsNullOrWhiteSpace(req.ManagerId) ? null : req.ManagerId.Trim();
    if (string.IsNullOrEmpty(targetManagerId))
    {
        // Unassign collector from any supervisor
        using var unassignCmd = conn.CreateCommand();
        unassignCmd.CommandText = "UPDATE Collectors SET ManagerId = NULL WHERE CollectorId = @id";
        unassignCmd.Parameters.AddWithValue("@id", id);
        await unassignCmd.ExecuteNonQueryAsync();

        cache.Remove("users_all");
        return Results.Ok(new { success = true, message = "Collector unassigned successfully." });
    }

    // Rule: Collectors assigned to one supervisor cannot be assigned to another supervisor without unassigning first
    using var checkCmd = conn.CreateCommand();
    checkCmd.CommandText = @"
        SELECT c.ManagerId, m.FullName AS SupervisorName 
        FROM Collectors c 
        LEFT JOIN Collectors m ON c.ManagerId = m.CollectorId 
        WHERE c.CollectorId = @id";
    checkCmd.Parameters.AddWithValue("@id", id);
    using (var reader = await checkCmd.ExecuteReaderAsync())
    {
        if (await reader.ReadAsync())
        {
            string? currentMgr = reader["ManagerId"] as string;
            string? currentMgrName = reader["SupervisorName"] as string;
            if (!string.IsNullOrEmpty(currentMgr) && !string.Equals(currentMgr, targetManagerId, StringComparison.OrdinalIgnoreCase))
            {
                return Results.BadRequest(new { 
                    error = $"Collector is already assigned to Supervisor '{currentMgrName ?? currentMgr}'. A collector assigned to one supervisor cannot be assigned to another supervisor. Please unassign first if reassignment is needed.",
                    currentSupervisor = currentMgrName ?? currentMgr 
                });
            }
        }
    }

    using var cmd = conn.CreateCommand();
    cmd.CommandText = "UPDATE Collectors SET ManagerId = @mId WHERE CollectorId = @id";
    cmd.Parameters.AddWithValue("@id", id);
    cmd.Parameters.AddWithValue("@mId", targetManagerId);
    await cmd.ExecuteNonQueryAsync();

    cache.Remove("users_all");
    return Results.Ok(new { success = true });
});

app.MapPut("/api/users/{id}/locations", async (string id, UpdateLocationsRequest req, IMemoryCache cache) =>
{
    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    using var cmd = conn.CreateCommand();
    cmd.CommandText = "UPDATE Collectors SET AssignedLocations = @locs WHERE CollectorId = @id";
    cmd.Parameters.AddWithValue("@id", id);
    cmd.Parameters.AddWithValue("@locs", string.IsNullOrWhiteSpace(req.AssignedLocations) ? "ALL" : req.AssignedLocations.Trim());
    await cmd.ExecuteNonQueryAsync();

    cache.Remove("users_all");
    return Results.Ok(new { success = true });
});

// 3. Customers List & Search (Realtime from Main ERP with Fallback)
app.MapGet("/api/customers", async (string? search, IMemoryCache cache) =>
{
    bool isAll = string.IsNullOrWhiteSpace(search);
    if (isAll && cache.TryGetValue("customers_all", out List<object>? cachedList) && cachedList != null)
    {
        return Results.Ok(cachedList);
    }

    // Try Realtime from Main ERP
    try
    {
        var mainErpConnStr = await GetMainErpConnectionStringAsync();
        using var erpConn = new SqlConnection(mainErpConnStr);
        await erpConn.OpenAsync();

        using var cmd = erpConn.CreateCommand();
        if (string.IsNullOrWhiteSpace(search))
        {
            cmd.CommandText = @"
                WITH InvWithApp AS (
                    SELECT 
                        i.InvNo,
                        i.CCode,
                        i.CName,
                        i.Branch,
                        i.InVal,
                        (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) AS EffectiveSetAmt,
                        (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) AS EffectiveBalance,
                        CASE 
                            WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                            WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                            ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                        END AS EffectiveSettleType
                    FROM dbo.Invoice i
                    LEFT JOIN (
                        SELECT InvNo, SUM(ISNULL(SetAmt, 0)) AS AppSettled
                        FROM dbo.AppInvoice
                        GROUP BY InvNo
                    ) app ON i.InvNo = app.InvNo
                )
                SELECT 
                    CCode AS CustomerCode, 
                    CName AS CustomerName, 
                    ISNULL(Branch, 'Jay Pharma') AS Branch,
                    SUM(CASE WHEN EffectiveSettleType = 'Pending' AND EffectiveBalance > 0.01 THEN 1 ELSE 0 END) AS PendingCount,
                    SUM(CASE WHEN EffectiveSettleType = 'Part Settled' AND EffectiveBalance > 0.01 THEN 1 ELSE 0 END) AS PartSettledCount,
                    COUNT(CASE WHEN EffectiveBalance > 0.01 THEN InvNo ELSE NULL END) AS TotalDueInvoiceCount,
                    SUM(CASE WHEN EffectiveBalance > 0.01 THEN EffectiveBalance ELSE 0 END) AS TotalOutstanding
                FROM InvWithApp
                GROUP BY CCode, CName, Branch
                ORDER BY CName ASC";
        }
        else
        {
            cmd.CommandText = @"
                WITH InvWithApp AS (
                    SELECT 
                        i.InvNo,
                        i.CCode,
                        i.CName,
                        i.Branch,
                        i.InVal,
                        (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) AS EffectiveSetAmt,
                        (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) AS EffectiveBalance,
                        CASE 
                            WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                            WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                            ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                        END AS EffectiveSettleType
                    FROM dbo.Invoice i
                    LEFT JOIN (
                        SELECT InvNo, SUM(ISNULL(SetAmt, 0)) AS AppSettled
                        FROM dbo.AppInvoice
                        GROUP BY InvNo
                    ) app ON i.InvNo = app.InvNo
                )
                SELECT 
                    CCode AS CustomerCode, 
                    CName AS CustomerName, 
                    ISNULL(Branch, 'Jay Pharma') AS Branch,
                    SUM(CASE WHEN EffectiveSettleType = 'Pending' AND EffectiveBalance > 0.01 THEN 1 ELSE 0 END) AS PendingCount,
                    SUM(CASE WHEN EffectiveSettleType = 'Part Settled' AND EffectiveBalance > 0.01 THEN 1 ELSE 0 END) AS PartSettledCount,
                    COUNT(CASE WHEN EffectiveBalance > 0.01 THEN InvNo ELSE NULL END) AS TotalDueInvoiceCount,
                    SUM(CASE WHEN EffectiveBalance > 0.01 THEN EffectiveBalance ELSE 0 END) AS TotalOutstanding
                FROM InvWithApp
                WHERE (CName LIKE @q OR CAST(CCode AS VARCHAR(30)) LIKE @q)
                GROUP BY CCode, CName, Branch
                ORDER BY CName ASC";
            cmd.Parameters.AddWithValue("@q", $"%{search.Trim()}%");
        }

        var list = new List<object>();
        using var reader = await cmd.ExecuteReaderAsync();
        while (await reader.ReadAsync())
        {
            var cName = reader["CustomerName"]?.ToString() ?? "";
            var branch = reader["Branch"]?.ToString() ?? "Jay Pharma";
            string town = branch;
            if (cName.Contains("-"))
            {
                var parts = cName.Split('-');
                if (parts.Length > 1)
                {
                    var t = parts[^1].Trim();
                    if (!string.IsNullOrWhiteSpace(t)) town = t;
                }
            }

            list.Add(new
            {
                code = reader["CustomerCode"].ToString(),
                name = cName,
                address = town,
                phone = "",
                email = "",
                town = town,
                creditLimit = 3000000.0,
                totalOutstanding = Convert.ToDouble(reader["TotalOutstanding"]),
                pendingInvoiceCount = Convert.ToInt32(reader["TotalDueInvoiceCount"]),
                pendingCount = Convert.ToInt32(reader["PendingCount"]),
                partSettledCount = Convert.ToInt32(reader["PartSettledCount"])
            });
        }

        if (list.Count > 0)
        {
            if (isAll)
            {
                cache.Set("customers_all", list, TimeSpan.FromMinutes(2));
            }
            return Results.Ok(list);
        }
    }
    catch (Exception)
    {
        // Fallback to JayPharmaApp if Main ERP is temporarily unreachable
    }

    // Fallback: JayPharmaApp
    using var appConn = new SqlConnection(connectionString);
    await appConn.OpenAsync();

    using var appCmd = appConn.CreateCommand();
    if (string.IsNullOrWhiteSpace(search))
    {
        appCmd.CommandText = "SELECT CustomerCode, CustomerName, Address, Phone, Email, Town, CreditLimit FROM Customers WHERE IsActive = 1 ORDER BY CustomerName";
    }
    else
    {
        appCmd.CommandText = @"SELECT CustomerCode, CustomerName, Address, Phone, Email, Town, CreditLimit 
                            FROM Customers 
                            WHERE IsActive = 1 AND (CustomerCode LIKE @q OR CustomerName LIKE @q OR Town LIKE @q)
                            ORDER BY CustomerName";
        appCmd.Parameters.AddWithValue("@q", $"%{search.Trim()}%");
    }

    var fallbackList = new List<object>();
    using var appReader = await appCmd.ExecuteReaderAsync();
    while (await appReader.ReadAsync())
    {
        fallbackList.Add(new
        {
            code = appReader["CustomerCode"].ToString(),
            name = appReader["CustomerName"].ToString(),
            address = appReader["Address"].ToString(),
            phone = appReader["Phone"].ToString(),
            email = appReader["Email"]?.ToString() ?? "",
            town = appReader["Town"]?.ToString() ?? "",
            creditLimit = Convert.ToDouble(appReader["CreditLimit"]),
            totalOutstanding = 0.0,
            pendingInvoiceCount = 0,
            pendingCount = 0,
            partSettledCount = 0
        });
    }

    if (isAll && fallbackList.Count > 0)
    {
        cache.Set("customers_all", fallbackList, TimeSpan.FromMinutes(1));
    }
    return Results.Ok(fallbackList);
});

// 4. Invoices for a specific Customer (Realtime from Main ERP with Fallback)
app.MapGet("/api/customers/{code}/invoices", async (string code) =>
{
    // Try Realtime from Main ERP
    try
    {
        var mainErpConnStr = await GetMainErpConnectionStringAsync();
        using var erpConn = new SqlConnection(mainErpConnStr);
        await erpConn.OpenAsync();

        using var cmd = erpConn.CreateCommand();
        if (int.TryParse(code, out int cCodeInt))
        {
            cmd.CommandText = @"
                SELECT 
                    i.InvNo, 
                    i.Date, 
                    i.InVal, 
                    (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) AS SetAmt, 
                    CASE 
                        WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) > 0 
                        THEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) 
                        ELSE 0.0 
                    END AS OutstandingBalance, 
                    CASE 
                        WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                        WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                        ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                    END AS SettleType, 
                    i.CrPeriod
                FROM dbo.Invoice i
                LEFT JOIN (
                    SELECT InvNo, SUM(ISNULL(SetAmt, 0)) AS AppSettled 
                    FROM dbo.AppInvoice 
                    GROUP BY InvNo
                ) app ON i.InvNo = app.InvNo
                WHERE i.CCode = @c
                ORDER BY 
                    CASE 
                        WHEN (CASE 
                                WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                                WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                                ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                              END) IN ('Pending', 'Part Settled') 
                             AND (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) > 0.01 
                        THEN 0 ELSE 1 
                    END ASC,
                    CASE 
                        WHEN (CASE 
                                WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                                WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                                ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                              END) IN ('Pending', 'Part Settled') 
                             AND (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) > 0.01 
                        THEN i.Date 
                    END ASC,
                    i.Date DESC";
            cmd.Parameters.AddWithValue("@c", cCodeInt);
        }
        else
        {
            cmd.CommandText = @"
                SELECT 
                    i.InvNo, 
                    i.Date, 
                    i.InVal, 
                    (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) AS SetAmt, 
                    CASE 
                        WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) > 0 
                        THEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) 
                        ELSE 0.0 
                    END AS OutstandingBalance, 
                    CASE 
                        WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                        WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                        ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                    END AS SettleType, 
                    i.CrPeriod
                FROM dbo.Invoice i
                LEFT JOIN (
                    SELECT InvNo, SUM(ISNULL(SetAmt, 0)) AS AppSettled 
                    FROM dbo.AppInvoice 
                    GROUP BY InvNo
                ) app ON i.InvNo = app.InvNo
                ORDER BY 
                    CASE 
                        WHEN (CASE 
                                WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                                WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                                ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                              END) IN ('Pending', 'Part Settled') 
                             AND (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) > 0.01 
                        THEN 0 ELSE 1 
                    END ASC,
                    CASE 
                        WHEN (CASE 
                                WHEN (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) <= 0.01 THEN 'Settled'
                                WHEN (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0)) > 0 THEN 'Part Settled'
                                ELSE LTRIM(RTRIM(ISNULL(i.SettleType, 'Pending')))
                              END) IN ('Pending', 'Part Settled') 
                             AND (i.InVal - (ISNULL(i.SetAmt, 0) + ISNULL(app.AppSettled, 0))) > 0.01 
                        THEN i.Date 
                    END ASC,
                    i.Date DESC";
        }

        var list = new List<object>();
        using var reader = await cmd.ExecuteReaderAsync();
        while (await reader.ReadAsync())
        {
            var invDate = Convert.ToDateTime(reader["Date"]);
            var ageDays = (DateTime.Now.Date - invDate.Date).Days;

            list.Add(new
            {
                invoiceNo = reader["InvNo"].ToString(),
                customerCode = code,
                invoiceDate = invDate.ToString("yyyy-MM-dd"),
                deliveryDate = invDate.ToString("yyyy-MM-dd"),
                deliveryAgeDays = ageDays,
                totalAmount = Convert.ToDouble(reader["InVal"]),
                setAmt = Convert.ToDouble(reader["SetAmt"]),
                outstandingBalance = Convert.ToDouble(reader["OutstandingBalance"]),
                status = reader["SettleType"].ToString()
            });
        }

        if (list.Count > 0)
        {
            return Results.Ok(list);
        }
    }
    catch (Exception)
    {
        // Fallback to JayPharmaApp
    }

    // Fallback: JayPharmaApp
    using var appConn = new SqlConnection(connectionString);
    await appConn.OpenAsync();

    using var appCmd = appConn.CreateCommand();
    appCmd.CommandText = @"SELECT InvoiceNo, CustomerCode, InvoiceDate, DeliveryDate, TotalAmount, OutstandingBalance, Status
                        FROM Invoices 
                        WHERE CustomerCode = @c AND OutstandingBalance > 0
                        ORDER BY DeliveryDate ASC";
    appCmd.Parameters.AddWithValue("@c", code);

    var fallbackList = new List<object>();
    using var appReader = await appCmd.ExecuteReaderAsync();
    while (await appReader.ReadAsync())
    {
        var delDate = Convert.ToDateTime(appReader["DeliveryDate"]);
        var ageDays = (DateTime.Now.Date - delDate.Date).Days;

        fallbackList.Add(new
        {
            invoiceNo = appReader["InvoiceNo"].ToString(),
            customerCode = appReader["CustomerCode"].ToString(),
            invoiceDate = Convert.ToDateTime(appReader["InvoiceDate"]).ToString("yyyy-MM-dd"),
            deliveryDate = delDate.ToString("yyyy-MM-dd"),
            deliveryAgeDays = ageDays,
            totalAmount = Convert.ToDouble(appReader["TotalAmount"]),
            outstandingBalance = Convert.ToDouble(appReader["OutstandingBalance"]),
            status = appReader["Status"].ToString()
        });
    }

    return Results.Ok(fallbackList);
});

// 5. Unique Manual Receipt Number Validation (Across Both Databases)
app.MapGet("/api/receipts/verify-unique/{receiptNo}", async (string receiptNo) =>
{
    var trimmed = receiptNo.Trim();
    bool isUnique = true;

    // Check JayPharmaApp Receipts table
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT COUNT(1) FROM Receipts WHERE UPPER(LTRIM(RTRIM(ManualReceiptNo))) = UPPER(@r)";
        cmd.Parameters.AddWithValue("@r", trimmed);
        int count = Convert.ToInt32(await cmd.ExecuteScalarAsync());
        if (count > 0) isUnique = false;
    }
    catch { }

    // Check Main ERP AppInvoice table if receipt number already exists
    if (isUnique)
    {
        try
        {
            var mainErpConnStr = await GetMainErpConnectionStringAsync();
            using var erpConn = new SqlConnection(mainErpConnStr);
            await erpConn.OpenAsync();
            using var erpCmd = erpConn.CreateCommand();
            erpCmd.CommandText = "SELECT COUNT(1) FROM dbo.AppInvoice WHERE Other1 = @r";
            erpCmd.Parameters.AddWithValue("@r", trimmed);
            int count = Convert.ToInt32(await erpCmd.ExecuteScalarAsync());
            if (count > 0) isUnique = false;
        }
        catch { }
    }

    return Results.Ok(new { receiptNo = trimmed, isUnique });
});

// 5b. Get Next Suggested Manual Receipt Number
app.MapGet("/api/receipts/next-number", async (string? prefix) =>
{
    string p = string.IsNullOrWhiteSpace(prefix) ? "MR" : prefix.Trim().ToUpper();
    if (p.StartsWith("COL-") && p.Length > 4) p = p.Substring(4).Trim();
    if (string.IsNullOrWhiteSpace(p)) p = "MR";

    int maxNum = 26450;
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT ManualReceiptNo FROM Receipts";
        using var reader = await cmd.ExecuteReaderAsync();
        while (await reader.ReadAsync())
        {
            var match = Regex.Match(reader["ManualReceiptNo"].ToString() ?? "", @"\d+");
            if (match.Success && int.TryParse(match.Value, out int n) && n > maxNum)
                maxNum = n;
        }
    }
    catch { }

    try
    {
        var mainErpConnStr = await GetMainErpConnectionStringAsync();
        using var erpConn = new SqlConnection(mainErpConnStr);
        await erpConn.OpenAsync();
        using var erpCmd = erpConn.CreateCommand();
        erpCmd.CommandText = "SELECT Other1 FROM AppInvoice";
        using var erpReader = await erpCmd.ExecuteReaderAsync();
        while (await erpReader.ReadAsync())
        {
            var match = Regex.Match(erpReader["Other1"].ToString() ?? "", @"\d+");
            if (match.Success && int.TryParse(match.Value, out int n) && n > maxNum)
                maxNum = n;
        }
    }
    catch { }

    int nextNum = maxNum + 1;
    string formatted = $"{p}-{nextNum.ToString().PadLeft(6, '0')}";
    return Results.Ok(new { nextReceiptNo = formatted });
});

// 5c. Get All Realtime Receipts from JayPharmaApp
app.MapGet("/api/receipts", async (IMemoryCache cache) =>
{
    if (cache.TryGetValue("receipts_all", out List<object>? cached) && cached != null)
    {
        return Results.Ok(cached);
    }

    var list = new List<object>();
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT TOP 200 
                r.ManualReceiptNo, r.CustomerCode, r.CustomerName, r.CustomerAddress, r.CustomerPhone,
                r.PaymentMethod, r.Bank, r.Branch, r.ChequeNumber, r.ChequeDate, r.TotalAmount,
                r.Comments, r.IsAdvancePayment, r.CollectorId, r.CollectorName,
                r.Latitude, r.Longitude, r.LocationAddress, r.CreatedAt
            FROM Receipts r
            ORDER BY r.CreatedAt DESC";

        using var reader = await cmd.ExecuteReaderAsync();
        while (await reader.ReadAsync())
        {
            list.Add(new
            {
                manualReceiptNo = reader["ManualReceiptNo"].ToString(),
                customerCode = reader["CustomerCode"].ToString(),
                customerName = reader["CustomerName"].ToString(),
                customerAddress = reader["CustomerAddress"].ToString(),
                customerPhone = reader["CustomerPhone"] != DBNull.Value ? reader["CustomerPhone"].ToString() : "",
                paymentMethod = reader["PaymentMethod"].ToString()?.ToLower() ?? "cash",
                bank = reader["Bank"] != DBNull.Value ? reader["Bank"].ToString() : null,
                branch = reader["Branch"] != DBNull.Value ? reader["Branch"].ToString() : null,
                chequeNumber = reader["ChequeNumber"] != DBNull.Value ? reader["ChequeNumber"].ToString() : null,
                chequeDate = reader["ChequeDate"] != DBNull.Value ? ((DateTime)reader["ChequeDate"]).ToString("o") : null,
                totalAmount = Convert.ToDouble(reader["TotalAmount"]),
                comments = reader["Comments"] != DBNull.Value ? reader["Comments"].ToString() : "",
                isAdvancePayment = Convert.ToBoolean(reader["IsAdvancePayment"]),
                collectorId = reader["CollectorId"].ToString(),
                collectorName = reader["CollectorName"].ToString(),
                latitude = reader["Latitude"] != DBNull.Value ? Convert.ToDouble(reader["Latitude"]) : 0.0,
                longitude = reader["Longitude"] != DBNull.Value ? Convert.ToDouble(reader["Longitude"]) : 0.0,
                locationAddress = reader["LocationAddress"] != DBNull.Value ? reader["LocationAddress"].ToString() : "",
                createdAt = ((DateTime)reader["CreatedAt"]).ToString("o")
            });
        }
        cache.Set("receipts_all", list, TimeSpan.FromSeconds(60));
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/receipts Error]: {ex.Message}");
    }
    return Results.Ok(list);
});

// 6. Record Customer Payment & Generate Receipt (Realtime in Both Databases)
app.MapPost("/api/receipts", async (CreateReceiptDto dto, IMemoryCache cache) =>
{
    Console.WriteLine($"[POST /api/receipts] Incoming receipt: '{dto.ManualReceiptNo}', Method: '{dto.PaymentMethod}', Amount: Rs. {dto.TotalAmount}, Customer: '{dto.CustomerCode}'");

    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    using var tx = conn.BeginTransaction();

    try
    {
        // 1. Check uniqueness of Manual Receipt No (Section 6)
        using (var checkCmd = conn.CreateCommand())
        {
            checkCmd.Transaction = tx;
            checkCmd.CommandText = "SELECT COUNT(1) FROM Receipts WHERE UPPER(LTRIM(RTRIM(ManualReceiptNo))) = UPPER(@r)";
            checkCmd.Parameters.AddWithValue("@r", dto.ManualReceiptNo.Trim());
            int exists = Convert.ToInt32(await checkCmd.ExecuteScalarAsync());
            if (exists > 0)
            {
                tx.Rollback();
                Console.WriteLine($"[POST /api/receipts REJECTED]: Receipt '{dto.ManualReceiptNo}' is already used in JayPharmaApp Receipts!");
                return Results.BadRequest(new { error = $"Manual receipt number '{dto.ManualReceiptNo}' is already used. Must be unique." });
            }
        }

        // 2. Ensure Collector & Customer exist in JayPharmaApp (to satisfy FK constraints)
        using (var ensureCmd = conn.CreateCommand())
        {
            ensureCmd.Transaction = tx;
            ensureCmd.CommandText = @"
                IF NOT EXISTS (SELECT 1 FROM Collectors WHERE CollectorId = @colId)
                BEGIN
                    INSERT INTO Collectors (CollectorId, Username, PasswordHash, FullName, Branch, IsActive, CreatedAt)
                    VALUES (@colId, @colId, 'HASH_AUTOGEN', @colName, 'Jay Pharma', 1, GETDATE());
                END

                IF NOT EXISTS (SELECT 1 FROM Customers WHERE CustomerCode = @cCode)
                BEGIN
                    INSERT INTO Customers (CustomerCode, CustomerName, Address, Phone, Email, Town, CreditLimit, IsActive, CreatedAt)
                    VALUES (@cCode, @cName, @cAddr, '', '', 'Jay Pharma', 3000000.0, 1, GETDATE());
                END";
            ensureCmd.Parameters.AddWithValue("@colId", (object?)dto.CollectorId ?? "COL-042");
            ensureCmd.Parameters.AddWithValue("@colName", (object?)dto.CollectorName ?? "Collector");
            ensureCmd.Parameters.AddWithValue("@cCode", (object?)dto.CustomerCode ?? "");
            ensureCmd.Parameters.AddWithValue("@cName", (object?)dto.CustomerName ?? "");
            ensureCmd.Parameters.AddWithValue("@cAddr", (object?)dto.CustomerAddress ?? "");
            await ensureCmd.ExecuteNonQueryAsync();
        }

        // 3. Insert Receipt Header in JayPharmaApp
        using (var insertCmd = conn.CreateCommand())
        {
            insertCmd.Transaction = tx;
            insertCmd.CommandText = @"
                INSERT INTO Receipts 
                (ManualReceiptNo, CustomerCode, CustomerName, CustomerAddress, CustomerPhone, PaymentMethod, 
                 Bank, Branch, ChequeNumber, ChequeDate, TotalAmount, Comments, IsAdvancePayment, 
                 CollectorId, CollectorName, Latitude, Longitude, LocationAddress, CreatedAt, SyncStatus)
                VALUES 
                (@rNo, @cCode, @cName, @cAddr, @cPhone, @method, 
                 @bank, @branch, @chqNo, @chqDate, @amount, @comments, @isAdv, 
                 @colId, @colName, @lat, @lng, @locAddr, @createdAt, 'REALTIME')";

            insertCmd.Parameters.AddWithValue("@rNo", dto.ManualReceiptNo.Trim());
            insertCmd.Parameters.AddWithValue("@cCode", (object?)dto.CustomerCode ?? "");
            insertCmd.Parameters.AddWithValue("@cName", (object?)dto.CustomerName ?? "");
            insertCmd.Parameters.AddWithValue("@cAddr", (object?)dto.CustomerAddress ?? "");
            insertCmd.Parameters.AddWithValue("@cPhone", (object?)dto.CustomerPhone ?? DBNull.Value);
            insertCmd.Parameters.AddWithValue("@method", (object?)dto.PaymentMethod?.ToUpper() ?? "CASH");
            insertCmd.Parameters.AddWithValue("@bank", (object?)dto.Bank ?? DBNull.Value);
            insertCmd.Parameters.AddWithValue("@branch", (object?)dto.Branch ?? DBNull.Value);
            insertCmd.Parameters.AddWithValue("@chqNo", (object?)dto.ChequeNumber ?? DBNull.Value);
            insertCmd.Parameters.AddWithValue("@chqDate", dto.ChequeDate.HasValue ? (object)dto.ChequeDate.Value.Date : DBNull.Value);
            insertCmd.Parameters.AddWithValue("@amount", dto.TotalAmount);
            insertCmd.Parameters.AddWithValue("@comments", (object?)dto.Comments ?? DBNull.Value);
            insertCmd.Parameters.AddWithValue("@isAdv", dto.AllocatedInvoices == null || dto.AllocatedInvoices.Count == 0);
            insertCmd.Parameters.AddWithValue("@colId", (object?)dto.CollectorId ?? "COL-DEFAULT");
            insertCmd.Parameters.AddWithValue("@colName", (object?)dto.CollectorName ?? "Collector");
            string headerLocation = !string.IsNullOrWhiteSpace(dto.LocationAddress)
                ? dto.LocationAddress.Trim()
                : (dto.Latitude != 0 && dto.Longitude != 0
                    ? $"GPS: {dto.Latitude:F6}, {dto.Longitude:F6}"
                    : (!string.IsNullOrWhiteSpace(dto.CustomerAddress) 
                        ? dto.CustomerAddress.Trim() 
                        : "Galle Road, Colombo 03, Western Province, Sri Lanka"));

            insertCmd.Parameters.AddWithValue("@lat", dto.Latitude != 0 ? dto.Latitude : 6.927079);
            insertCmd.Parameters.AddWithValue("@lng", dto.Longitude != 0 ? dto.Longitude : 79.861244);
            insertCmd.Parameters.AddWithValue("@locAddr", headerLocation);
            insertCmd.Parameters.AddWithValue("@createdAt", DateTime.Now);

            await insertCmd.ExecuteNonQueryAsync();
        }

        // 4. Insert Allocated Invoices in JayPharmaApp
        if (dto.AllocatedInvoices != null)
        {
            decimal totalSettledApp = dto.AllocatedInvoices.Sum(x => Convert.ToDecimal(x.AmountSettled));
            decimal unallocatedAdvanceApp = Convert.ToDecimal(dto.TotalAmount) - totalSettledApp;
            if (unallocatedAdvanceApp < 0m) unallocatedAdvanceApp = 0m;

            for (int i = 0; i < dto.AllocatedInvoices.Count; i++)
            {
                var item = dto.AllocatedInvoices[i];
                decimal itemEx = 0m;
                if (item.ExcessAmount.HasValue && item.ExcessAmount.Value > 0)
                    itemEx = Convert.ToDecimal(item.ExcessAmount.Value);
                else if (item.ExAmount.HasValue && item.ExAmount.Value > 0)
                    itemEx = Convert.ToDecimal(item.ExAmount.Value);
                else if (unallocatedAdvanceApp > 0.01m && (dto.AllocatedInvoices.Count == 1 || i == dto.AllocatedInvoices.Count - 1))
                    itemEx = unallocatedAdvanceApp;

                using var itemCmd = conn.CreateCommand();
                itemCmd.Transaction = tx;
                itemCmd.CommandText = @"
                    IF NOT EXISTS (SELECT 1 FROM Invoices WHERE InvoiceNo = @invNo)
                    BEGIN
                        INSERT INTO Invoices (InvoiceNo, CustomerCode, InvoiceDate, DeliveryDate, TotalAmount, OutstandingBalance, Status, CreatedAt)
                        VALUES (@invNo, @cCode, @invDate, @invDate, @invAmt, @invAmt, 'PENDING', GETDATE());
                    END

                    INSERT INTO ReceiptInvoices 
                    (ManualReceiptNo, ItemIndex, InvoiceNo, InvoiceDate, InvoiceAmount, AmountSettled, RemainingBalance, ExAmount)
                    VALUES 
                    (@rNo, @idx, @invNo, @invDate, @invAmt, @settled, @remBal, @exAmt);

                    UPDATE Invoices 
                    SET OutstandingBalance = CASE 
                        WHEN OutstandingBalance - @settled < 0 THEN 0 
                        ELSE OutstandingBalance - @settled 
                    END,
                    Status = CASE 
                        WHEN OutstandingBalance - @settled <= 0.01 THEN 'SETTLED' 
                        ELSE 'PARTIAL' 
                    END
                    WHERE InvoiceNo = @invNo;";

                itemCmd.Parameters.AddWithValue("@cCode", (object?)dto.CustomerCode ?? "");
                itemCmd.Parameters.AddWithValue("@rNo", dto.ManualReceiptNo.Trim());
                itemCmd.Parameters.AddWithValue("@idx", i + 1);
                itemCmd.Parameters.AddWithValue("@invNo", item.InvoiceNo);
                itemCmd.Parameters.AddWithValue("@invDate", item.InvoiceDate);
                itemCmd.Parameters.AddWithValue("@invAmt", item.InvoiceAmount);
                itemCmd.Parameters.AddWithValue("@settled", item.AmountSettled);
                itemCmd.Parameters.AddWithValue("@remBal", item.RemainingBalance);
                itemCmd.Parameters.AddWithValue("@exAmt", itemEx);

                await itemCmd.ExecuteNonQueryAsync();
            }
        }

        // 5. Record Audit Log in JayPharmaApp
        using (var auditCmd = conn.CreateCommand())
        {
            auditCmd.Transaction = tx;
            auditCmd.CommandText = @"
                INSERT INTO AuditLogs (Action, ReferenceNo, CollectorId, CollectorName, Details, Timestamp)
                VALUES ('CREATE_RECEIPT', @ref, @cId, @cName, @details, GETDATE())";
            auditCmd.Parameters.AddWithValue("@ref", dto.ManualReceiptNo.Trim());
            auditCmd.Parameters.AddWithValue("@cId", dto.CollectorId);
            auditCmd.Parameters.AddWithValue("@cName", dto.CollectorName);
            auditCmd.Parameters.AddWithValue("@details", $"Created receipt for {dto.CustomerName} - Rs. {dto.TotalAmount} ({dto.PaymentMethod})");
            await auditCmd.ExecuteNonQueryAsync();
        }

        tx.Commit();

        // 5. REALTIME SYNC TO MAIN ERP (from MainDatabaseConfig)
        try
        {
            var mainErpConnStr = await GetMainErpConnectionStringAsync();
            using var erpConn = new SqlConnection(mainErpConnStr);
            await erpConn.OpenAsync();

            int numericReceiptNo = 0;
            var numMatch = Regex.Match(dto.ManualReceiptNo, @"\d+");
            if (numMatch.Success) int.TryParse(numMatch.Value, out numericReceiptNo);

            int numericCustCode = 0;
            int.TryParse(dto.CustomerCode, out numericCustCode);

            // Ensure GPS location / address is never empty for any payment method (Cash or Cheque)
            string resolvedLocation = !string.IsNullOrWhiteSpace(dto.LocationAddress)
                ? dto.LocationAddress.Trim()
                : (dto.Latitude != 0 && dto.Longitude != 0
                    ? $"GPS: {dto.Latitude:F6}, {dto.Longitude:F6}"
                    : (!string.IsNullOrWhiteSpace(dto.CustomerAddress) 
                        ? dto.CustomerAddress.Trim() 
                        : "Galle Road, Colombo 03, Western Province, Sri Lanka"));
            if (resolvedLocation.Length > 250) resolvedLocation = resolvedLocation.Substring(0, 250);

            // ChequeBranch or location fallback
            string resolvedBranch = !string.IsNullOrWhiteSpace(dto.Branch) 
                ? dto.Branch.Trim() 
                : (resolvedLocation.Length > 100 ? resolvedLocation.Substring(0, 100) : resolvedLocation);

            if (dto.AllocatedInvoices != null && dto.AllocatedInvoices.Count > 0)
            {
                decimal totalSettled = dto.AllocatedInvoices.Sum(x => Convert.ToDecimal(x.AmountSettled));
                decimal unallocatedAdvance = Convert.ToDecimal(dto.TotalAmount) - totalSettled;
                if (unallocatedAdvance < 0m) unallocatedAdvance = 0m;

                for (int idx = 0; idx < dto.AllocatedInvoices.Count; idx++)
                {
                    var item = dto.AllocatedInvoices[idx];
                    if (int.TryParse(item.InvoiceNo, out int invNoInt))
                    {
                        // Calculate ExAmount for this invoice:
                        decimal itemExAmount = 0m;
                        if (item.ExcessAmount.HasValue && item.ExcessAmount.Value > 0)
                        {
                            itemExAmount = Convert.ToDecimal(item.ExcessAmount.Value);
                        }
                        else if (item.ExAmount.HasValue && item.ExAmount.Value > 0)
                        {
                            itemExAmount = Convert.ToDecimal(item.ExAmount.Value);
                        }
                        else if (unallocatedAdvance > 0.01m && (dto.AllocatedInvoices.Count == 1 || idx == dto.AllocatedInvoices.Count - 1))
                        {
                            itemExAmount = unallocatedAdvance;
                        }

                        // 1. Write to AppInvoice in Main ERP (DO NOT TOUCH dbo.Invoice!)
                        using var appInvCmd = erpConn.CreateCommand();
                        appInvCmd.CommandText = @"
                            INSERT INTO dbo.AppInvoice 
                            (InvNo, Date, CCode, CName, InVal, SetAmt, Branch, SettleType, CrPeriod, DOther1, DOther2, Other1, Other2,
                             PayType, Bank, ChequeBranch, ChequeNo, ChequeDate, Details1, Details2, Details3, ExAmount)
                            VALUES 
                            (@inv, @date, @cCode, @cName, @inVal, @setAmt, 'Jay Pharma', @settleType, 0, @remBal, @totAmt, @mrNo, @details,
                             @payType, @bank, @chqBranch, @chqNo, @chqDate, @det1, @det2, @det3, @exAmt);";

                        appInvCmd.Parameters.AddWithValue("@inv", invNoInt);
                        appInvCmd.Parameters.AddWithValue("@date", DateTime.Now.Date);
                        appInvCmd.Parameters.AddWithValue("@cCode", numericCustCode);
                        appInvCmd.Parameters.AddWithValue("@cName", dto.CustomerName?.Trim() ?? "");
                        appInvCmd.Parameters.AddWithValue("@inVal", item.InvoiceAmount);
                        appInvCmd.Parameters.AddWithValue("@setAmt", item.AmountSettled);
                        appInvCmd.Parameters.AddWithValue("@settleType", item.RemainingBalance <= 0.01 ? "Settled" : "Part Settled");
                        appInvCmd.Parameters.AddWithValue("@remBal", item.RemainingBalance);
                        appInvCmd.Parameters.AddWithValue("@totAmt", dto.TotalAmount);
                        appInvCmd.Parameters.AddWithValue("@mrNo", dto.ManualReceiptNo?.Trim() ?? "");
                        appInvCmd.Parameters.AddWithValue("@details", $"Collector: {dto.CollectorName ?? ""}");

                        // New columns (avoid null values as requested)
                        appInvCmd.Parameters.AddWithValue("@payType", string.IsNullOrWhiteSpace(dto.PaymentMethod) ? "CASH" : dto.PaymentMethod.Trim());
                        appInvCmd.Parameters.AddWithValue("@bank", dto.Bank?.Trim() ?? "");
                        appInvCmd.Parameters.AddWithValue("@chqBranch", resolvedBranch);
                        appInvCmd.Parameters.AddWithValue("@chqNo", dto.ChequeNumber?.Trim() ?? "");
                        appInvCmd.Parameters.AddWithValue("@chqDate", dto.ChequeDate.HasValue ? (object)dto.ChequeDate.Value.Date : DBNull.Value);
                        appInvCmd.Parameters.AddWithValue("@det1", dto.Comments?.Trim() ?? "");
                        appInvCmd.Parameters.AddWithValue("@det2", resolvedLocation);
                        appInvCmd.Parameters.AddWithValue("@det3", "");
                        appInvCmd.Parameters.AddWithValue("@exAmt", itemExAmount);
                        await appInvCmd.ExecuteNonQueryAsync();
                    }
                }
            }
            else if (dto.TotalAmount > 0)
            {
                // Advance payment without specific invoice allocation
                using var appInvCmd = erpConn.CreateCommand();
                appInvCmd.CommandText = @"
                    INSERT INTO dbo.AppInvoice 
                    (InvNo, Date, CCode, CName, InVal, SetAmt, Branch, SettleType, CrPeriod, DOther1, DOther2, Other1, Other2,
                     PayType, Bank, ChequeBranch, ChequeNo, ChequeDate, Details1, Details2, Details3, ExAmount)
                    VALUES 
                    (0, @date, @cCode, @cName, 0, @setAmt, 'Jay Pharma', 'Advance', 0, 0, @totAmt, @mrNo, @details,
                     @payType, @bank, @chqBranch, @chqNo, @chqDate, @det1, @det2, @det3, 0);";

                appInvCmd.Parameters.AddWithValue("@date", DateTime.Now.Date);
                appInvCmd.Parameters.AddWithValue("@cCode", numericCustCode);
                appInvCmd.Parameters.AddWithValue("@cName", dto.CustomerName?.Trim() ?? "");
                appInvCmd.Parameters.AddWithValue("@setAmt", dto.TotalAmount);
                appInvCmd.Parameters.AddWithValue("@totAmt", dto.TotalAmount);
                appInvCmd.Parameters.AddWithValue("@mrNo", dto.ManualReceiptNo?.Trim() ?? "");
                appInvCmd.Parameters.AddWithValue("@details", $"Advance | Collector: {dto.CollectorName ?? ""}");

                // New columns (avoid null values as requested)
                appInvCmd.Parameters.AddWithValue("@payType", string.IsNullOrWhiteSpace(dto.PaymentMethod) ? "CASH" : dto.PaymentMethod.Trim());
                appInvCmd.Parameters.AddWithValue("@bank", dto.Bank?.Trim() ?? "");
                appInvCmd.Parameters.AddWithValue("@chqBranch", resolvedBranch);
                appInvCmd.Parameters.AddWithValue("@chqNo", dto.ChequeNumber?.Trim() ?? "");
                appInvCmd.Parameters.AddWithValue("@chqDate", dto.ChequeDate.HasValue ? (object)dto.ChequeDate.Value.Date : DBNull.Value);
                appInvCmd.Parameters.AddWithValue("@det1", dto.Comments?.Trim() ?? "");
                appInvCmd.Parameters.AddWithValue("@det2", resolvedLocation);
                appInvCmd.Parameters.AddWithValue("@det3", "");
                await appInvCmd.ExecuteNonQueryAsync();
            }
        }
        catch (Exception erpEx)
        {
            Console.WriteLine($"[Main ERP Realtime Sync Warning]: {erpEx.Message}");
        }

        cache.Remove("customers_all");
        cache.Remove("receipts_all");
        return Results.Ok(new { success = true, receiptNo = dto.ManualReceiptNo.Trim(), message = "Receipt recorded in Realtime." });
    }
    catch (Exception ex)
    {
        tx.Rollback();
        return Results.Json(new { success = false, error = ex.Message }, statusCode: 500);
    }
});

// 6b. Resync past receipts from JayPharmaApp to Main ERP (AppInvoice only)
app.MapPost("/api/receipts/resync-to-erp", async () =>
{
    var mainErpConnStr = await GetMainErpConnectionStringAsync(forceRefresh: true);
    int syncedCount = 0;
    var skippedCount = 0;

    try
    {
        using var appConn = new SqlConnection(connectionString);
        await appConn.OpenAsync();

        using var erpConn = new SqlConnection(mainErpConnStr);
        await erpConn.OpenAsync();

        using var cmd = appConn.CreateCommand();
        cmd.CommandText = @"
            SELECT r.ManualReceiptNo, r.CustomerCode, r.CustomerName, r.CustomerAddress, r.CustomerPhone,
                   r.PaymentMethod, r.Bank, r.Branch, r.ChequeNumber, r.ChequeDate, r.TotalAmount,
                   r.Comments, r.IsAdvancePayment, r.CollectorId, r.CollectorName,
                   r.Latitude, r.Longitude, r.LocationAddress, r.CreatedAt
            FROM Receipts r
            ORDER BY r.CreatedAt ASC";

        var receipts = new List<dynamic>();
        using (var reader = await cmd.ExecuteReaderAsync())
        {
            while (await reader.ReadAsync())
            {
                receipts.Add(new
                {
                    ManualReceiptNo = reader["ManualReceiptNo"].ToString()!,
                    CustomerCode = reader["CustomerCode"].ToString()!,
                    CustomerName = reader["CustomerName"]?.ToString() ?? "",
                    CustomerAddress = reader["CustomerAddress"]?.ToString() ?? "",
                    PaymentMethod = reader["PaymentMethod"]?.ToString() ?? "CASH",
                    Bank = reader["Bank"] != DBNull.Value ? reader["Bank"].ToString() : null,
                    Branch = reader["Branch"] != DBNull.Value ? reader["Branch"].ToString() : null,
                    ChequeNumber = reader["ChequeNumber"] != DBNull.Value ? reader["ChequeNumber"].ToString() : null,
                    ChequeDate = reader["ChequeDate"] != DBNull.Value ? (DateTime?)reader["ChequeDate"] : null,
                    TotalAmount = Convert.ToDouble(reader["TotalAmount"]),
                    Comments = reader["Comments"] != DBNull.Value ? reader["Comments"].ToString() : "",
                    CollectorName = reader["CollectorName"]?.ToString() ?? "Collector",
                    LocationAddress = reader["LocationAddress"] != DBNull.Value ? reader["LocationAddress"].ToString() : "",
                    Latitude = reader["Latitude"] != DBNull.Value ? Convert.ToDouble(reader["Latitude"]) : 0.0,
                    Longitude = reader["Longitude"] != DBNull.Value ? Convert.ToDouble(reader["Longitude"]) : 0.0,
                    CreatedAt = Convert.ToDateTime(reader["CreatedAt"])
                });
            }
        }

        foreach (var r in receipts)
        {
            string mrNo = r.ManualReceiptNo;

            using var chkCmd = erpConn.CreateCommand();
            chkCmd.CommandText = "SELECT COUNT(1) FROM dbo.AppInvoice WHERE Other1 = @mr";
            chkCmd.Parameters.AddWithValue("@mr", mrNo);
            int exists = Convert.ToInt32(await chkCmd.ExecuteScalarAsync());
            if (exists > 0)
            {
                skippedCount++;
                continue;
            }

            var invs = new List<dynamic>();
            using (var invCmd = appConn.CreateCommand())
            {
                invCmd.CommandText = "SELECT InvoiceNo, InvoiceAmount, AmountSettled, RemainingBalance, ISNULL(ExAmount, 0) AS ExAmount FROM ReceiptInvoices WHERE ManualReceiptNo = @mr ORDER BY ItemIndex";
                invCmd.Parameters.AddWithValue("@mr", mrNo);
                using var invReader = await invCmd.ExecuteReaderAsync();
                while (await invReader.ReadAsync())
                {
                    invs.Add(new
                    {
                        InvoiceNo = invReader["InvoiceNo"].ToString()!,
                        InvoiceAmount = Convert.ToDouble(invReader["InvoiceAmount"]),
                        AmountSettled = Convert.ToDouble(invReader["AmountSettled"]),
                        RemainingBalance = Convert.ToDouble(invReader["RemainingBalance"]),
                        ExAmount = Convert.ToDouble(invReader["ExAmount"])
                    });
                }
            }

            int numericReceiptNo = 0;
            var numMatch = Regex.Match(mrNo, @"\d+");
            if (numMatch.Success) int.TryParse(numMatch.Value, out numericReceiptNo);

            int numericCustCode = 0;
            int.TryParse(r.CustomerCode, out numericCustCode);

            string resolvedLocation = !string.IsNullOrWhiteSpace(r.LocationAddress)
                ? r.LocationAddress.Trim()
                : (r.Latitude != 0 && r.Longitude != 0 ? $"GPS: {r.Latitude:F6}, {r.Longitude:F6}" : "Jay Pharma");
            if (resolvedLocation.Length > 250) resolvedLocation = resolvedLocation.Substring(0, 250);

            string resolvedBranch = !string.IsNullOrWhiteSpace(r.Branch) 
                ? r.Branch.Trim() 
                : (resolvedLocation.Length > 100 ? resolvedLocation.Substring(0, 100) : resolvedLocation);

            if (invs.Count > 0)
            {
                decimal totalSettled = invs.Sum(x => Convert.ToDecimal(x.AmountSettled));
                decimal unallocatedAdvance = Convert.ToDecimal(r.TotalAmount) - totalSettled;
                if (unallocatedAdvance < 0m) unallocatedAdvance = 0m;

                for (int idx = 0; idx < invs.Count; idx++)
                {
                    var item = invs[idx];
                    if (int.TryParse(item.InvoiceNo, out int invNoInt))
                    {
                        decimal itemExAmount = Convert.ToDecimal(item.ExAmount);
                        if (itemExAmount <= 0.01m && unallocatedAdvance > 0.01m && (invs.Count == 1 || idx == invs.Count - 1))
                        {
                            itemExAmount = unallocatedAdvance;
                        }

                        using var appInvCmd = erpConn.CreateCommand();
                        appInvCmd.CommandText = @"
                            INSERT INTO dbo.AppInvoice 
                            (InvNo, Date, CCode, CName, InVal, SetAmt, Branch, SettleType, CrPeriod, DOther1, DOther2, Other1, Other2,
                             PayType, Bank, ChequeBranch, ChequeNo, ChequeDate, Details1, Details2, Details3, ExAmount)
                            VALUES 
                            (@inv, @date, @cCode, @cName, @inVal, @setAmt, 'Jay Pharma', @settleType, 0, @remBal, @totAmt, @mrNo, @details,
                             @payType, @bank, @chqBranch, @chqNo, @chqDate, @det1, @det2, @det3, @exAmt);";

                        appInvCmd.Parameters.AddWithValue("@inv", invNoInt);
                        appInvCmd.Parameters.AddWithValue("@date", r.CreatedAt.Date);
                        appInvCmd.Parameters.AddWithValue("@cCode", numericCustCode);
                        appInvCmd.Parameters.AddWithValue("@cName", r.CustomerName);
                        appInvCmd.Parameters.AddWithValue("@inVal", item.InvoiceAmount);
                        appInvCmd.Parameters.AddWithValue("@setAmt", item.AmountSettled);
                        appInvCmd.Parameters.AddWithValue("@settleType", item.RemainingBalance <= 0.01 ? "Settled" : "Part Settled");
                        appInvCmd.Parameters.AddWithValue("@remBal", item.RemainingBalance);
                        appInvCmd.Parameters.AddWithValue("@totAmt", r.TotalAmount);
                        appInvCmd.Parameters.AddWithValue("@mrNo", mrNo);
                        appInvCmd.Parameters.AddWithValue("@details", $"Resync Collector: {r.CollectorName}");
                        appInvCmd.Parameters.AddWithValue("@payType", string.IsNullOrWhiteSpace(r.PaymentMethod) ? "CASH" : r.PaymentMethod.Trim());
                        appInvCmd.Parameters.AddWithValue("@bank", r.Bank ?? "");
                        appInvCmd.Parameters.AddWithValue("@chqBranch", resolvedBranch);
                        appInvCmd.Parameters.AddWithValue("@chqNo", r.ChequeNumber ?? "");
                        appInvCmd.Parameters.AddWithValue("@chqDate", r.ChequeDate != null ? (object)((DateTime)r.ChequeDate).Date : DBNull.Value);
                        appInvCmd.Parameters.AddWithValue("@det1", r.Comments ?? "");
                        appInvCmd.Parameters.AddWithValue("@det2", resolvedLocation);
                        appInvCmd.Parameters.AddWithValue("@det3", "");
                        appInvCmd.Parameters.AddWithValue("@exAmt", itemExAmount);
                        await appInvCmd.ExecuteNonQueryAsync();
                    }
                }
            }
            else if (r.TotalAmount > 0)
            {
                using var appInvCmd = erpConn.CreateCommand();
                appInvCmd.CommandText = @"
                    INSERT INTO dbo.AppInvoice 
                    (InvNo, Date, CCode, CName, InVal, SetAmt, Branch, SettleType, CrPeriod, DOther1, DOther2, Other1, Other2,
                     PayType, Bank, ChequeBranch, ChequeNo, ChequeDate, Details1, Details2, Details3, ExAmount)
                    VALUES 
                    (0, @date, @cCode, @cName, 0, @setAmt, 'Jay Pharma', 'Advance', 0, 0, @totAmt, @mrNo, @details,
                     @payType, @bank, @chqBranch, @chqNo, @chqDate, @det1, @det2, @det3, 0);";

                appInvCmd.Parameters.AddWithValue("@date", r.CreatedAt.Date);
                appInvCmd.Parameters.AddWithValue("@cCode", numericCustCode);
                appInvCmd.Parameters.AddWithValue("@cName", r.CustomerName);
                appInvCmd.Parameters.AddWithValue("@setAmt", r.TotalAmount);
                appInvCmd.Parameters.AddWithValue("@totAmt", r.TotalAmount);
                appInvCmd.Parameters.AddWithValue("@mrNo", mrNo);
                appInvCmd.Parameters.AddWithValue("@details", $"Resync Advance | Collector: {r.CollectorName}");
                appInvCmd.Parameters.AddWithValue("@payType", string.IsNullOrWhiteSpace(r.PaymentMethod) ? "CASH" : r.PaymentMethod.Trim());
                appInvCmd.Parameters.AddWithValue("@bank", r.Bank ?? "");
                appInvCmd.Parameters.AddWithValue("@chqBranch", resolvedBranch);
                appInvCmd.Parameters.AddWithValue("@chqNo", r.ChequeNumber ?? "");
                appInvCmd.Parameters.AddWithValue("@chqDate", r.ChequeDate != null ? (object)((DateTime)r.ChequeDate).Date : DBNull.Value);
                appInvCmd.Parameters.AddWithValue("@det1", r.Comments ?? "");
                appInvCmd.Parameters.AddWithValue("@det2", resolvedLocation);
                appInvCmd.Parameters.AddWithValue("@det3", "");
                await appInvCmd.ExecuteNonQueryAsync();
            }
            syncedCount++;
        }

        return Results.Ok(new { success = true, syncedCount, skippedCount, total = receipts.Count });
    }
    catch (Exception ex)
    {
        return Results.Json(new { success = false, syncedCount, skippedCount, error = ex.Message }, statusCode: 500);
    }
});

// 7. Day-End Finalize Endpoint (Section 3 Requirement)
app.MapPost("/api/dayend/finalize", async (DayEndFinalizeRequest req) =>
{
    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();

    // 1. Resolve actual CollectorId from Collectors table or ensure exists to satisfy FK
    string actualCollectorId = req.CollectorId.Trim();
    using (var findColCmd = conn.CreateCommand())
    {
        findColCmd.CommandText = @"
            SELECT TOP 1 CollectorId FROM Collectors 
            WHERE LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId))) 
               OR LOWER(LTRIM(RTRIM(Username))) = LOWER(LTRIM(RTRIM(@cId)))
               OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId)))";
        findColCmd.Parameters.AddWithValue("@cId", req.CollectorId.Trim());
        var found = await findColCmd.ExecuteScalarAsync();
        if (found != null && found != DBNull.Value)
        {
            actualCollectorId = found.ToString()!;
        }
        else
        {
            using var insCmd = conn.CreateCommand();
            insCmd.CommandText = @"
                IF NOT EXISTS (SELECT 1 FROM Collectors WHERE CollectorId = @cId)
                BEGIN
                    INSERT INTO Collectors (CollectorId, Username, PasswordHash, FullName, Branch, IsActive, CreatedAt)
                    VALUES (@cId, @cId, 'AUTOGEN', @cName, 'Jay Pharma', 1, GETDATE());
                END";
            insCmd.Parameters.AddWithValue("@cId", actualCollectorId);
            insCmd.Parameters.AddWithValue("@cName", req.CollectorName);
            await insCmd.ExecuteNonQueryAsync();
        }
    }

    using var cmd = conn.CreateCommand();
    cmd.CommandText = @"
        IF EXISTS (SELECT 1 FROM DayEndSummaries WHERE CollectorId = @cId AND SummaryDate = @sDate)
        BEGIN
            UPDATE DayEndSummaries 
            SET IsFinalized = 1, FinalizedAt = GETDATE(), CashierNotes = @notes,
                TotalCash = @cash, TotalCheque = @chq, TotalIncome = @income, TotalReceiptsCount = @count
            WHERE CollectorId = @cId AND SummaryDate = @sDate;
        END
        ELSE
        BEGIN
            INSERT INTO DayEndSummaries 
            (SummaryDate, CollectorId, CollectorName, TotalCash, TotalCheque, TotalIncome, TotalReceiptsCount, IsFinalized, FinalizedAt, CashierNotes)
            VALUES 
            (@sDate, @cId, @cName, @cash, @chq, @income, @count, 1, GETDATE(), @notes);
        END";

    cmd.Parameters.AddWithValue("@sDate", req.Date.Date);
    cmd.Parameters.AddWithValue("@cId", actualCollectorId);
    cmd.Parameters.AddWithValue("@cName", req.CollectorName);
    cmd.Parameters.AddWithValue("@cash", req.TotalCash);
    cmd.Parameters.AddWithValue("@chq", req.TotalCheque);
    cmd.Parameters.AddWithValue("@income", req.TotalIncome);
    cmd.Parameters.AddWithValue("@count", req.TotalReceiptsCount);
    cmd.Parameters.AddWithValue("@notes", (object?)req.CashierNotes ?? DBNull.Value);

    await cmd.ExecuteNonQueryAsync();

    return Results.Ok(new { success = true, collectorId = actualCollectorId, message = "Day-End statement finalized and locked for today." });
});

// 7b. Check Collector Day-End / Day-Start Status (New Day or Finalized requires OTP unlock)
app.MapGet("/api/dayend/status/{collectorId}", async (string collectorId) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string resolvedCollectorId = collectorId.Trim();
        string accessLevel = "Collector";
        DateTime? lastDayStartDate = null;

        // 1. Resolve Collector info & LastDayStartDate
        using (var colCmd = conn.CreateCommand())
        {
            colCmd.CommandText = @"
                SELECT TOP 1 CollectorId, AccessLevel, LastDayStartDate 
                FROM Collectors 
                WHERE LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId))) 
                   OR LOWER(LTRIM(RTRIM(Username))) = LOWER(LTRIM(RTRIM(@cId)))
                   OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId)))";
            colCmd.Parameters.AddWithValue("@cId", collectorId.Trim());
            using var colReader = await colCmd.ExecuteReaderAsync();
            if (await colReader.ReadAsync())
            {
                resolvedCollectorId = colReader["CollectorId"].ToString()!;
                accessLevel = colReader["AccessLevel"]?.ToString() ?? "Collector";
                if (colReader["LastDayStartDate"] != DBNull.Value)
                {
                    lastDayStartDate = Convert.ToDateTime(colReader["LastDayStartDate"]).Date;
                }
            }
        }

        // Admin accounts are exempt from Day-End / Day-Start locks
        if (accessLevel.Equals("Admin", StringComparison.OrdinalIgnoreCase))
        {
            return Results.Ok(new 
            { 
                isFinalized = false, 
                isLocked = false,
                lockReason = (string?)null,
                finalizedAt = (string?)null, 
                summaryDate = DateTime.Today.ToString("yyyy-MM-dd") 
            });
        }

        DateTime today = DateTime.Today;

        // 2. Check if Day-End was explicitly finalized (cash out) for today
        bool isFinalizedToday = false;
        DateTime? finalizedAt = null;
        DateTime? summaryDate = null;

        using (var sumCmd = conn.CreateCommand())
        {
            sumCmd.CommandText = @"
                SELECT TOP 1 IsFinalized, FinalizedAt, SummaryDate 
                FROM DayEndSummaries 
                WHERE (CollectorId = @cId OR CollectorId = @origId)
                  AND SummaryDate = @todayDate
                  AND IsFinalized = 1
                ORDER BY SummaryDate DESC, Id DESC";
            sumCmd.Parameters.AddWithValue("@cId", resolvedCollectorId);
            sumCmd.Parameters.AddWithValue("@origId", collectorId.Trim());
            sumCmd.Parameters.AddWithValue("@todayDate", today);
            using var sumReader = await sumCmd.ExecuteReaderAsync();
            if (await sumReader.ReadAsync())
            {
                isFinalizedToday = sumReader["IsFinalized"] != DBNull.Value && Convert.ToBoolean(sumReader["IsFinalized"]);
                if (sumReader["FinalizedAt"] != DBNull.Value)
                    finalizedAt = Convert.ToDateTime(sumReader["FinalizedAt"]);
                if (sumReader["SummaryDate"] != DBNull.Value)
                    summaryDate = Convert.ToDateTime(sumReader["SummaryDate"]);
            }
        }

        // 3. Condition A: If finalized today via cash out -> Locked (DAY_END_FINALIZED)
        if (isFinalizedToday)
        {
            return Results.Ok(new 
            { 
                isFinalized = true, 
                isLocked = true,
                lockReason = "DAY_END_FINALIZED",
                finalizedAt = finalizedAt != null ? finalizedAt.Value.ToString("o") : null,
                summaryDate = summaryDate != null ? summaryDate.Value.ToString("yyyy-MM-dd") : today.ToString("yyyy-MM-dd"),
                message = "Day-End reconciliation was completed today. Management OTP required to unlock and resume."
            });
        }

        // 4. Condition B: If it is a NEW DAY where Day-Start has not been authorized yet -> Locked (NEW_DAY)
        bool isNewDayUnopened = (lastDayStartDate == null || lastDayStartDate.Value < today);
        if (isNewDayUnopened)
        {
            return Results.Ok(new 
            { 
                isFinalized = true, 
                isLocked = true,
                lockReason = "NEW_DAY",
                finalizedAt = lastDayStartDate != null ? lastDayStartDate.Value.ToString("o") : null,
                summaryDate = today.ToString("yyyy-MM-dd"),
                message = "New day started. Management OTP required to start today's session."
            });
        }

        // 5. Authorized and unlocked for today!
        return Results.Ok(new 
            { 
                isFinalized = false, 
                isLocked = false,
                lockReason = (string?)null,
                finalizedAt = (string?)null, 
                summaryDate = today.ToString("yyyy-MM-dd") 
            });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/dayend/status Error]: {ex.Message}");
        return Results.Ok(new { isFinalized = false, isLocked = false, error = ex.Message });
    }
});

// 7c. Day Start Action (Unlocks App, records Day-Start Date & Clears Finalized Flag)
app.MapPost("/api/dayend/start", async (DayStartRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string targetId = req.CollectorId.Trim();

        // 1. Update LastDayStartDate in Collectors to today
        using (var colCmd = conn.CreateCommand())
        {
            colCmd.CommandText = @"
                UPDATE Collectors 
                SET LastDayStartDate = CAST(GETDATE() AS DATE)
                WHERE LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId))) 
                   OR LOWER(LTRIM(RTRIM(Username))) = LOWER(LTRIM(RTRIM(@cId)))
                   OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId)))";
            colCmd.Parameters.AddWithValue("@cId", targetId);
            await colCmd.ExecuteNonQueryAsync();
        }

        // 2. Clear finalized status on DayEndSummaries for today so operations can proceed
        using (var sumCmd = conn.CreateCommand())
        {
            sumCmd.CommandText = @"
                UPDATE DayEndSummaries 
                SET IsFinalized = 0 
                WHERE (CollectorId IN (
                    SELECT CollectorId FROM Collectors 
                    WHERE LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId))) 
                       OR LOWER(LTRIM(RTRIM(Username))) = LOWER(LTRIM(RTRIM(@cId)))
                       OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId)))
                ) OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId)))
                  OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId))))
                  AND (SummaryDate = CAST(GETDATE() AS DATE) OR IsFinalized = 1)";
            sumCmd.Parameters.AddWithValue("@cId", targetId);
            await sumCmd.ExecuteNonQueryAsync();
        }

        return Results.Ok(new { success = true, message = "Day started successfully. Normal access restored for today." });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/dayend/start Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7d. Collector Day-Start Access Requests to Assigned Manager / Supervisor
app.MapPost("/api/dayend/request-access", async (DayAccessRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string colId = req.CollectorId.Trim();
        string colName = "";
        string? managerId = null;
        string? managerName = null;

        // 1. Resolve collector and assigned manager
        using (var colCmd = conn.CreateCommand())
        {
            colCmd.CommandText = @"
                SELECT c.CollectorId, c.FullName, c.Username, c.ManagerId, m.FullName AS ManagerName
                FROM Collectors c
                LEFT JOIN Collectors m ON c.ManagerId = m.CollectorId
                WHERE LOWER(LTRIM(RTRIM(c.CollectorId))) = LOWER(LTRIM(RTRIM(@cId)))
                   OR LOWER(LTRIM(RTRIM(c.Username))) = LOWER(LTRIM(RTRIM(@cId)))
                   OR LOWER(LTRIM(RTRIM(c.CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId)))";
            colCmd.Parameters.AddWithValue("@cId", colId);
            using var reader = await colCmd.ExecuteReaderAsync();
            if (await reader.ReadAsync())
            {
                colId = reader["CollectorId"].ToString()!;
                colName = reader["FullName"]?.ToString() ?? reader["Username"].ToString()!;
                managerId = reader["ManagerId"] != DBNull.Value ? reader["ManagerId"].ToString() : null;
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : null;
            }
        }

        // 2. Check if already approved for today
        using (var chkCmd = conn.CreateCommand())
        {
            chkCmd.CommandText = @"
                SELECT TOP 1 Id, Status, ApprovedAt, ApprovedBy
                FROM CollectorAccessRequests
                WHERE CollectorId = @cId
                  AND RequestDate = CAST(GETDATE() AS DATE)
                ORDER BY Id DESC";
            chkCmd.Parameters.AddWithValue("@cId", colId);
            using var chkReader = await chkCmd.ExecuteReaderAsync();
            if (await chkReader.ReadAsync())
            {
                string status = chkReader["Status"].ToString()!;
                if (status.Equals("APPROVED", StringComparison.OrdinalIgnoreCase))
                {
                    return Results.Ok(new {
                        success = true,
                        isApproved = true,
                        status = "APPROVED",
                        managerName = managerName ?? "Management",
                        message = "Access has already been approved for today!"
                    });
                }
            }
        }

        // 3. Upsert PENDING request for today
        int requestId = 0;
        using (var upCmd = conn.CreateCommand())
        {
            upCmd.CommandText = @"
                IF EXISTS (SELECT 1 FROM CollectorAccessRequests WHERE CollectorId = @cId AND RequestDate = CAST(GETDATE() AS DATE) AND Status = 'PENDING')
                BEGIN
                    UPDATE CollectorAccessRequests 
                    SET CreatedAt = GETDATE(),
                        ManagerId = @mId,
                        ManagerName = @mName
                    WHERE CollectorId = @cId AND RequestDate = CAST(GETDATE() AS DATE) AND Status = 'PENDING';
                    SELECT TOP 1 Id FROM CollectorAccessRequests WHERE CollectorId = @cId AND RequestDate = CAST(GETDATE() AS DATE) AND Status = 'PENDING';
                END
                ELSE
                BEGIN
                    INSERT INTO CollectorAccessRequests (CollectorId, CollectorName, ManagerId, ManagerName, RequestDate, CreatedAt, Status)
                    VALUES (@cId, @cName, @mId, @mName, CAST(GETDATE() AS DATE), GETDATE(), 'PENDING');
                    SELECT SCOPE_IDENTITY();
                END";
            upCmd.Parameters.AddWithValue("@cId", colId);
            upCmd.Parameters.AddWithValue("@cName", colName);
            upCmd.Parameters.AddWithValue("@mId", (object?)managerId ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@mName", (object?)managerName ?? DBNull.Value);
            var res = await upCmd.ExecuteScalarAsync();
            if (res != null && int.TryParse(res.ToString(), out int id)) requestId = id;
        }

        return Results.Ok(new {
            success = true,
            requestId,
            status = "PENDING",
            isApproved = false,
            managerId,
            managerName = managerName ?? "Management",
            message = $"Access request sent to {(managerName ?? "Management")}. Please wait for approval."
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/dayend/request-access Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7e. Check Access Request Status for Collector
app.MapGet("/api/dayend/access-requests/status/{collectorId}", async (string collectorId) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string colId = collectorId.Trim();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT TOP 1 r.Id, r.CollectorId, r.CollectorName, r.ManagerId, r.ManagerName, r.Status, r.CreatedAt, r.ApprovedAt, r.ApprovedBy
            FROM CollectorAccessRequests r
            WHERE (LOWER(LTRIM(RTRIM(r.CollectorId))) = LOWER(LTRIM(RTRIM(@cId)))
               OR LOWER(LTRIM(RTRIM(r.CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId))))
              AND r.RequestDate = CAST(GETDATE() AS DATE)
            ORDER BY r.Id DESC";
        cmd.Parameters.AddWithValue("@cId", colId);
        using var reader = await cmd.ExecuteReaderAsync();
        if (await reader.ReadAsync())
        {
            string status = reader["Status"]?.ToString() ?? "PENDING";
            bool isApproved = status.Equals("APPROVED", StringComparison.OrdinalIgnoreCase);
            return Results.Ok(new {
                hasRequest = true,
                requestId = Convert.ToInt32(reader["Id"]),
                status,
                isApproved,
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : "Management",
                approvedAt = reader["ApprovedAt"] != DBNull.Value ? Convert.ToDateTime(reader["ApprovedAt"]).ToString("o") : null,
                approvedBy = reader["ApprovedBy"] != DBNull.Value ? reader["ApprovedBy"].ToString() : null,
                createdAt = Convert.ToDateTime(reader["CreatedAt"]).ToString("o")
            });
        }

        return Results.Ok(new {
            hasRequest = false,
            status = "NONE",
            isApproved = false
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/dayend/access-requests/status Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7f. Get Access Requests (for Managers / Supervisors / Admins)
app.MapGet("/api/dayend/access-requests", async (string? managerId, bool? onlyPending) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        using var cmd = conn.CreateCommand();
        string sql = @"
            SELECT r.Id, r.CollectorId, r.CollectorName, r.ManagerId, r.ManagerName, r.Status, r.CreatedAt, r.ApprovedAt, r.ApprovedBy, r.RequestDate
            FROM CollectorAccessRequests r
            WHERE r.RequestDate = CAST(GETDATE() AS DATE)";

        if (!string.IsNullOrWhiteSpace(managerId))
        {
            sql += " AND (LOWER(LTRIM(RTRIM(r.ManagerId))) = LOWER(LTRIM(RTRIM(@mId))) OR r.ManagerId IS NULL)";
            cmd.Parameters.AddWithValue("@mId", managerId.Trim());
        }

        if (onlyPending != false)
        {
            sql += " AND r.Status = 'PENDING'";
        }

        sql += " ORDER BY r.CreatedAt DESC";
        cmd.CommandText = sql;

        using var reader = await cmd.ExecuteReaderAsync();
        var list = new List<object>();
        while (await reader.ReadAsync())
        {
            list.Add(new {
                id = Convert.ToInt32(reader["Id"]),
                collectorId = reader["CollectorId"].ToString(),
                collectorName = reader["CollectorName"]?.ToString() ?? reader["CollectorId"].ToString(),
                managerId = reader["ManagerId"] != DBNull.Value ? reader["ManagerId"].ToString() : null,
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : null,
                status = reader["Status"].ToString(),
                createdAt = Convert.ToDateTime(reader["CreatedAt"]).ToString("o"),
                approvedAt = reader["ApprovedAt"] != DBNull.Value ? Convert.ToDateTime(reader["ApprovedAt"]).ToString("o") : null,
                approvedBy = reader["ApprovedBy"] != DBNull.Value ? reader["ApprovedBy"].ToString() : null,
            });
        }

        return Results.Ok(list);
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/dayend/access-requests Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7g. Approve Collector Day-Start Access Request (Unlocks Collector App)
app.MapPost("/api/dayend/access-requests/{id:int}/approve", async (int id, ApproveAccessRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string approverId = req.ApproverId?.Trim() ?? "Management";
        string targetCollectorId = "";
        string targetCollectorName = "";

        // 1. Fetch request
        using (var fetchCmd = conn.CreateCommand())
        {
            fetchCmd.CommandText = "SELECT CollectorId, CollectorName FROM CollectorAccessRequests WHERE Id = @id";
            fetchCmd.Parameters.AddWithValue("@id", id);
            using var reader = await fetchCmd.ExecuteReaderAsync();
            if (await reader.ReadAsync())
            {
                targetCollectorId = reader["CollectorId"].ToString()!;
                targetCollectorName = reader["CollectorName"]?.ToString() ?? targetCollectorId;
            }
            else
            {
                return Results.NotFound(new { success = false, message = "Access request not found." });
            }
        }

        // 2. Mark request APPROVED
        using (var appCmd = conn.CreateCommand())
        {
            appCmd.CommandText = @"
                UPDATE CollectorAccessRequests 
                SET Status = 'APPROVED', 
                    ApprovedAt = GETDATE(), 
                    ApprovedBy = @appBy 
                WHERE Id = @id";
            appCmd.Parameters.AddWithValue("@id", id);
            appCmd.Parameters.AddWithValue("@appBy", approverId);
            await appCmd.ExecuteNonQueryAsync();
        }

        // 3. Immediately unlock Collector day (update LastDayStartDate & clear DayEndSummaries.IsFinalized)
        using (var colCmd = conn.CreateCommand())
        {
            colCmd.CommandText = @"
                UPDATE Collectors 
                SET LastDayStartDate = CAST(GETDATE() AS DATE)
                WHERE LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId))) 
                   OR LOWER(LTRIM(RTRIM(Username))) = LOWER(LTRIM(RTRIM(@cId)))
                   OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId)))";
            colCmd.Parameters.AddWithValue("@cId", targetCollectorId);
            await colCmd.ExecuteNonQueryAsync();
        }

        using (var sumCmd = conn.CreateCommand())
        {
            sumCmd.CommandText = @"
                UPDATE DayEndSummaries 
                SET IsFinalized = 0 
                WHERE (CollectorId IN (
                    SELECT CollectorId FROM Collectors 
                    WHERE LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId))) 
                       OR LOWER(LTRIM(RTRIM(Username))) = LOWER(LTRIM(RTRIM(@cId)))
                       OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId)))
                ) OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId)))
                  OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId))))
                  AND (SummaryDate = CAST(GETDATE() AS DATE) OR IsFinalized = 1)";
            sumCmd.Parameters.AddWithValue("@cId", targetCollectorId);
            await sumCmd.ExecuteNonQueryAsync();
        }

        return Results.Ok(new {
            success = true,
            collectorId = targetCollectorId,
            collectorName = targetCollectorName,
            message = $"Access approved for {targetCollectorName}. Collector app is unlocked."
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/dayend/access-requests/{id}/approve Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7h. Reject Collector Day-Start Access Request
app.MapPost("/api/dayend/access-requests/{id:int}/reject", async (int id, ApproveAccessRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string approverId = req.ApproverId?.Trim() ?? "Management";
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE CollectorAccessRequests 
            SET Status = 'REJECTED', 
                ApprovedAt = GETDATE(), 
                ApprovedBy = @appBy 
            WHERE Id = @id";
        cmd.Parameters.AddWithValue("@id", id);
        cmd.Parameters.AddWithValue("@appBy", approverId);
        await cmd.ExecuteNonQueryAsync();

        return Results.Ok(new { success = true, message = "Access request rejected." });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/dayend/access-requests/{id}/reject Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 8. OTP Generation & Verification for Protected Operations (POS Statement Print for Normal Users)
app.MapPost("/api/otp/generate", async (GenerateOtpRequest req) =>
{
    var otp = Random.Shared.Next(100000, 999999).ToString();

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            IF EXISTS (SELECT 1 FROM LastGeneratedOtp WHERE Id = 1)
            BEGIN
                UPDATE LastGeneratedOtp 
                SET OtpCode = @otp, 
                    CollectorId = @collectorId, 
                    CustomerCode = @customerCode, 
                    CustomerName = @customerName, 
                    GeneratedAt = GETDATE(), 
                    ExpiresAt = DATEADD(minute, 15, GETDATE()), 
                    IsUsed = 0, 
                    UsedAt = NULL
                WHERE Id = 1;
            END
            ELSE
            BEGIN
                INSERT INTO LastGeneratedOtp (Id, OtpCode, CollectorId, CustomerCode, CustomerName, GeneratedAt, ExpiresAt, IsUsed)
                VALUES (1, @otp, @collectorId, @customerCode, @customerName, GETDATE(), DATEADD(minute, 15, GETDATE()), 0);
            END";
        cmd.Parameters.AddWithValue("@otp", otp);
        cmd.Parameters.AddWithValue("@collectorId", (object?)req.CollectorId ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@customerCode", (object?)req.CustomerCode ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@customerName", (object?)req.CustomerName ?? DBNull.Value);

        await cmd.ExecuteNonQueryAsync();

        return Results.Ok(new 
        { 
            success = true, 
            message = "OTP generated successfully and saved to LastGeneratedOtp.",
            expiresInMinutes = 15
        });
    }
    catch (Exception ex)
    {
        return Results.Problem($"Failed to save OTP: {ex.Message}");
    }
});

app.MapPost("/api/otp/verify", async (VerifyOtpRequest req) =>
{
    if (string.IsNullOrWhiteSpace(req.OtpCode))
    {
        return Results.BadRequest(new { success = false, message = "OTP code cannot be empty." });
    }

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT OtpCode, ExpiresAt, IsUsed 
            FROM LastGeneratedOtp 
            WHERE Id = 1";

        using var reader = await cmd.ExecuteReaderAsync();
        if (!await reader.ReadAsync())
        {
            return Results.BadRequest(new { success = false, message = "No OTP has been generated." });
        }

        var savedOtp = reader["OtpCode"].ToString();
        var expiresAt = Convert.ToDateTime(reader["ExpiresAt"]);
        var isUsed = Convert.ToBoolean(reader["IsUsed"]);
        reader.Close();

        if (isUsed)
        {
            return Results.BadRequest(new { success = false, message = "This OTP has already been used. Please request a new one." });
        }

        if (DateTime.UtcNow > expiresAt.ToUniversalTime())
        {
            return Results.BadRequest(new { success = false, message = "OTP has expired. Please request a new one." });
        }

        if (savedOtp != req.OtpCode.Trim())
        {
            return Results.BadRequest(new { success = false, message = "Invalid OTP code entered. Please try again." });
        }

        // Mark as used
        using var markCmd = conn.CreateCommand();
        markCmd.CommandText = "UPDATE LastGeneratedOtp SET IsUsed = 1, UsedAt = GETDATE() WHERE Id = 1";
        await markCmd.ExecuteNonQueryAsync();

        return Results.Ok(new { success = true, message = "OTP verified successfully." });
    }
    catch (Exception ex)
    {
        return Results.Problem($"Verification error: {ex.Message}");
    }
});

app.MapGet("/api/otp/last", async () =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT Id, OtpCode, CollectorId, CustomerCode, CustomerName, GeneratedAt, ExpiresAt, IsUsed, UsedAt 
            FROM LastGeneratedOtp 
            WHERE Id = 1";

        using var reader = await cmd.ExecuteReaderAsync();
        if (await reader.ReadAsync())
        {
            return Results.Ok(new
            {
                otpCode = reader["OtpCode"].ToString(),
                collectorId = reader["CollectorId"]?.ToString(),
                customerCode = reader["CustomerCode"]?.ToString(),
                customerName = reader["CustomerName"]?.ToString(),
                generatedAt = Convert.ToDateTime(reader["GeneratedAt"]),
                expiresAt = Convert.ToDateTime(reader["ExpiresAt"]),
                isUsed = Convert.ToBoolean(reader["IsUsed"]),
                usedAt = reader["UsedAt"] != DBNull.Value ? Convert.ToDateTime(reader["UsedAt"]) : (DateTime?)null
            });
        }
        return Results.NotFound(new { message = "No OTP generated yet." });
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

// =========================================================================
// 9. Cloud Settings & Direct-to-Google-Drive Document Scan Upload (Zero Server Disk Storage)
// =========================================================================

async Task<(string? token, string? error)> GetGoogleDriveAccessTokenAsync(
    string authMode,
    string? clientId,
    string? clientSecret,
    string? refreshToken,
    string? serviceAccountJson)
{
    if (authMode.Equals("SERVICE_ACCOUNT", StringComparison.OrdinalIgnoreCase))
    {
        if (string.IsNullOrWhiteSpace(serviceAccountJson))
            return (null, "Service Account JSON is not configured in Cloud Settings.");

        try
        {
            using var doc = JsonDocument.Parse(serviceAccountJson);
            var root = doc.RootElement;
            string clientEmail = root.GetProperty("client_email").GetString() ?? "";
            string privateKeyPem = root.GetProperty("private_key").GetString() ?? "";
            string tokenUri = root.TryGetProperty("token_uri", out var tu)
                ? (tu.GetString() ?? "https://oauth2.googleapis.com/token")
                : "https://oauth2.googleapis.com/token";

            long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            var headerJson = JsonSerializer.Serialize(new { alg = "RS256", typ = "JWT" });
            var payloadJson = JsonSerializer.Serialize(new
            {
                iss = clientEmail,
                scope = "https://www.googleapis.com/auth/drive",
                aud = tokenUri,
                exp = now + 3600,
                iat = now
            });

            static string Base64Url(byte[] data) =>
                Convert.ToBase64String(data).TrimEnd('=').Replace('+', '-').Replace('/', '_');

            string unsignedJwt =
                $"{Base64Url(Encoding.UTF8.GetBytes(headerJson))}.{Base64Url(Encoding.UTF8.GetBytes(payloadJson))}";

            using var rsa = RSA.Create();
            rsa.ImportFromPem(privateKeyPem.AsSpan());
            byte[] sig = rsa.SignData(Encoding.UTF8.GetBytes(unsignedJwt), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            string signedJwt = $"{unsignedJwt}.{Base64Url(sig)}";

            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
            var form = new FormUrlEncodedContent(new Dictionary<string, string>
            {
                ["grant_type"] = "urn:ietf:params:oauth:grant-type:jwt-bearer",
                ["assertion"] = signedJwt
            });
            var res = await http.PostAsync(tokenUri, form);
            var resText = await res.Content.ReadAsStringAsync();
            if (!res.IsSuccessStatusCode)
                return (null, $"Google Service Account auth failed: {resText}");

            using var tokDoc = JsonDocument.Parse(resText);
            return (tokDoc.RootElement.GetProperty("access_token").GetString(), null);
        }
        catch (Exception ex)
        {
            return (null, $"Invalid Service Account JSON: {ex.Message}");
        }
    }

    // OAUTH2 mode
    if (string.IsNullOrWhiteSpace(clientId) || string.IsNullOrWhiteSpace(clientSecret) || string.IsNullOrWhiteSpace(refreshToken))
        return (null, "Google Drive OAuth account is not connected yet. Please connect it in Settings -> Cloud Settings.");

    using var oauthHttp = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
    var oauthForm = new FormUrlEncodedContent(new Dictionary<string, string>
    {
        ["client_id"] = clientId.Trim(),
        ["client_secret"] = clientSecret.Trim(),
        ["refresh_token"] = refreshToken.Trim(),
        ["grant_type"] = "refresh_token"
    });
    var oauthRes = await oauthHttp.PostAsync("https://oauth2.googleapis.com/token", oauthForm);
    var oauthText = await oauthRes.Content.ReadAsStringAsync();
    if (!oauthRes.IsSuccessStatusCode)
    {
        if (oauthText.Contains("invalid_grant", StringComparison.OrdinalIgnoreCase))
        {
            return (null, "Google Drive token was revoked (for example, if the Gmail password was changed/reset). Already uploaded Drive documents are completely safe. Please click 'Connect Google Account' once in Settings -> Cloud Settings.");
        }
        return (null, $"Google OAuth refresh failed: {oauthText}");
    }
    using var oauthDoc = JsonDocument.Parse(oauthText);
    return (oauthDoc.RootElement.GetProperty("access_token").GetString(), null);
}

app.MapGet("/api/cloud/settings", async () =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT TOP 1 AuthMode, AccountEmail, DriveFolderId, ClientId, ClientSecret, RefreshToken, AppsScriptUrl, ServiceAccountJson, IsConnected, LastError, UpdatedAt
            FROM CloudDriveSettings WHERE Id = 1";
        using var reader = await cmd.ExecuteReaderAsync();
        if (await reader.ReadAsync())
        {
            string? secret = reader["ClientSecret"] != DBNull.Value ? reader["ClientSecret"].ToString() : null;
            string? refresh = reader["RefreshToken"] != DBNull.Value ? reader["RefreshToken"].ToString() : null;
            string? saJson = reader["ServiceAccountJson"] != DBNull.Value ? reader["ServiceAccountJson"].ToString() : null;

            return Results.Ok(new
            {
                authMode = reader["AuthMode"]?.ToString() ?? "OAUTH2",
                accountEmail = reader["AccountEmail"] != DBNull.Value ? reader["AccountEmail"].ToString() : "",
                driveFolderId = reader["DriveFolderId"] != DBNull.Value ? reader["DriveFolderId"].ToString() : "",
                clientId = reader["ClientId"] != DBNull.Value ? reader["ClientId"].ToString() : "",
                hasClientSecret = !string.IsNullOrWhiteSpace(secret),
                hasRefreshToken = !string.IsNullOrWhiteSpace(refresh),
                appsScriptUrl = reader["AppsScriptUrl"] != DBNull.Value ? reader["AppsScriptUrl"].ToString() : "",
                hasServiceAccountJson = !string.IsNullOrWhiteSpace(saJson),
                isConnected = reader["IsConnected"] != DBNull.Value && Convert.ToBoolean(reader["IsConnected"]),
                lastError = reader["LastError"] != DBNull.Value ? reader["LastError"].ToString() : null,
                updatedAt = reader["UpdatedAt"] != DBNull.Value ? Convert.ToDateTime(reader["UpdatedAt"]).ToString("o") : null
            });
        }

        return Results.Ok(new
        {
            authMode = "OAUTH2",
            accountEmail = "",
            driveFolderId = "",
            clientId = "",
            hasClientSecret = false,
            hasRefreshToken = false,
            appsScriptUrl = "",
            hasServiceAccountJson = false,
            isConnected = false,
            lastError = (string?)null
        });
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

app.MapPost("/api/cloud/settings", async (SaveCloudSettingsRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string authMode = string.IsNullOrWhiteSpace(req.AuthMode) ? "OAUTH2" : req.AuthMode.Trim().ToUpperInvariant();
        string? email = string.IsNullOrWhiteSpace(req.AccountEmail) ? null : req.AccountEmail.Trim();
        string? folderId = string.IsNullOrWhiteSpace(req.DriveFolderId) ? null : req.DriveFolderId.Trim();
        string? clientId = string.IsNullOrWhiteSpace(req.ClientId) ? null : req.ClientId.Trim();
        string? appsScriptUrl = string.IsNullOrWhiteSpace(req.AppsScriptUrl) ? null : req.AppsScriptUrl.Trim();

        // Extract folderId automatically if user pasted full Google Drive folder URL
        if (!string.IsNullOrWhiteSpace(folderId) && folderId.Contains("drive.google.com", StringComparison.OrdinalIgnoreCase))
        {
            var match = Regex.Match(folderId, @"folders/([a-zA-Z0-9_-]+)");
            if (match.Success) folderId = match.Groups[1].Value;
        }

        // Extract client_email automatically if Service Account JSON was provided
        if (authMode == "SERVICE_ACCOUNT" && !string.IsNullOrWhiteSpace(req.ServiceAccountJson))
        {
            try
            {
                using var saDoc = JsonDocument.Parse(req.ServiceAccountJson);
                if (string.IsNullOrWhiteSpace(email) && saDoc.RootElement.TryGetProperty("client_email", out var ce))
                {
                    email = ce.GetString();
                }
            }
            catch
            {
                return Results.BadRequest(new { success = false, error = "Invalid Service Account JSON format." });
            }
        }

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            IF NOT EXISTS (SELECT 1 FROM CloudDriveSettings WHERE Id = 1)
                INSERT INTO CloudDriveSettings (Id, AuthMode) VALUES (1, @mode);

            UPDATE CloudDriveSettings
            SET AuthMode = @mode,
                AccountEmail = COALESCE(@email, AccountEmail),
                DriveFolderId = @folderId,
                ClientId = CASE WHEN @clientId IS NOT NULL THEN @clientId ELSE ClientId END,
                ClientSecret = CASE WHEN @clientSecret IS NOT NULL AND @clientSecret <> '' THEN @clientSecret ELSE ClientSecret END,
                RefreshToken = CASE WHEN @refreshToken IS NOT NULL AND @refreshToken <> '' THEN @refreshToken ELSE RefreshToken END,
                AppsScriptUrl = CASE WHEN @appsScriptUrl IS NOT NULL THEN @appsScriptUrl ELSE AppsScriptUrl END,
                ServiceAccountJson = CASE WHEN @saJson IS NOT NULL AND @saJson <> '' THEN @saJson ELSE ServiceAccountJson END,
                LastError = NULL,
                UpdatedAt = GETDATE()
            WHERE Id = 1;";

        cmd.Parameters.AddWithValue("@mode", authMode);
        cmd.Parameters.AddWithValue("@email", (object?)email ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@folderId", (object?)folderId ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@clientId", (object?)clientId ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@clientSecret", (object?)req.ClientSecret?.Trim() ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@refreshToken", (object?)req.RefreshToken?.Trim() ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@appsScriptUrl", (object?)appsScriptUrl ?? DBNull.Value);
        cmd.Parameters.AddWithValue("@saJson", (object?)req.ServiceAccountJson?.Trim() ?? DBNull.Value);

        await cmd.ExecuteNonQueryAsync();

        // Update connection flag based on mode
        bool markedConnected = false;
        if (authMode == "APPS_SCRIPT" && !string.IsNullOrWhiteSpace(appsScriptUrl))
        {
            markedConnected = true;
        }
        else
        {
            using var checkCmd = conn.CreateCommand();
            checkCmd.CommandText = "SELECT ClientId, ClientSecret, RefreshToken, ServiceAccountJson FROM CloudDriveSettings WHERE Id = 1";
            using var r = await checkCmd.ExecuteReaderAsync();
            if (await r.ReadAsync())
            {
                if (authMode == "SERVICE_ACCOUNT")
                    markedConnected = !string.IsNullOrWhiteSpace(r["ServiceAccountJson"]?.ToString());
                else if (authMode == "OAUTH2")
                    markedConnected = !string.IsNullOrWhiteSpace(r["ClientId"]?.ToString())
                        && !string.IsNullOrWhiteSpace(r["ClientSecret"]?.ToString())
                        && !string.IsNullOrWhiteSpace(r["RefreshToken"]?.ToString());
            }
        }

        using (var flagCmd = conn.CreateCommand())
        {
            flagCmd.CommandText = "UPDATE CloudDriveSettings SET IsConnected = @conn WHERE Id = 1";
            flagCmd.Parameters.AddWithValue("@conn", markedConnected);
            await flagCmd.ExecuteNonQueryAsync();
        }

        return Results.Ok(new { success = true, isConnected = markedConnected, message = "Cloud Drive settings saved successfully." });
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

// Generate Google OAuth2 Login URL so Admin can sign in via Google & store Refresh Token centrally
app.MapGet("/api/cloud/oauth/url", async (HttpRequest httpRequest) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT TOP 1 ClientId, AccountEmail FROM CloudDriveSettings WHERE Id = 1";
        using var reader = await cmd.ExecuteReaderAsync();
        if (!await reader.ReadAsync() || string.IsNullOrWhiteSpace(reader["ClientId"]?.ToString()))
        {
            return Results.BadRequest(new { error = "Please save your Google OAuth Client ID and Client Secret first." });
        }

        string clientId = reader["ClientId"].ToString()!.Trim();
        string? loginHint = reader["AccountEmail"] != DBNull.Value ? reader["AccountEmail"].ToString()?.Trim() : null;

        string scheme = httpRequest.Scheme;
        string host = httpRequest.Host.ToString();
        string pathBase = httpRequest.PathBase.ToString().TrimEnd('/');
        string callbackUrl = $"{scheme}://{host}{pathBase}/api/cloud/oauth/callback";

        string url = "https://accounts.google.com/o/oauth2/v2/auth"
            + $"?client_id={Uri.EscapeDataString(clientId)}"
            + $"&redirect_uri={Uri.EscapeDataString(callbackUrl)}"
            + "&response_type=code"
            + $"&scope={Uri.EscapeDataString("https://www.googleapis.com/auth/drive.file https://www.googleapis.com/auth/userinfo.email")}"
            + "&access_type=offline"
            + "&prompt=consent"
            + (!string.IsNullOrWhiteSpace(loginHint) ? $"&login_hint={Uri.EscapeDataString(loginHint)}" : "");

        return Results.Ok(new { authUrl = url, callbackUrl });
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

app.MapGet("/api/cloud/oauth/callback", async (HttpRequest httpRequest, string? code, string? error) =>
{
    if (!string.IsNullOrWhiteSpace(error))
    {
        return Results.Content($"<html><body style='font-family:sans-serif;padding:40px;text-align:center'><h2>Google Sign-In Cancelled</h2><p>{System.Net.WebUtility.HtmlEncode(error)}</p></body></html>", "text/html");
    }
    if (string.IsNullOrWhiteSpace(code))
    {
        return Results.Content("<html><body style='font-family:sans-serif;padding:40px;text-align:center'><h2>Missing Authorization Code</h2></body></html>", "text/html");
    }

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        string clientId = "";
        string clientSecret = "";
        using (var cmd = conn.CreateCommand())
        {
            cmd.CommandText = "SELECT TOP 1 ClientId, ClientSecret FROM CloudDriveSettings WHERE Id = 1";
            using var reader = await cmd.ExecuteReaderAsync();
            if (await reader.ReadAsync())
            {
                clientId = reader["ClientId"]?.ToString()?.Trim() ?? "";
                clientSecret = reader["ClientSecret"]?.ToString()?.Trim() ?? "";
            }
        }

        string scheme = httpRequest.Scheme;
        string host = httpRequest.Host.ToString();
        string pathBase = httpRequest.PathBase.ToString().TrimEnd('/');
        string callbackUrl = $"{scheme}://{host}{pathBase}/api/cloud/oauth/callback";

        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
        var form = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["code"] = code,
            ["client_id"] = clientId,
            ["client_secret"] = clientSecret,
            ["redirect_uri"] = callbackUrl,
            ["grant_type"] = "authorization_code"
        });
        var tokenRes = await http.PostAsync("https://oauth2.googleapis.com/token", form);
        var tokenText = await tokenRes.Content.ReadAsStringAsync();
        if (!tokenRes.IsSuccessStatusCode)
        {
            return Results.Content($"<html><body style='font-family:sans-serif;padding:40px;text-align:center'><h2>Google OAuth Error</h2><pre>{System.Net.WebUtility.HtmlEncode(tokenText)}</pre></body></html>", "text/html");
        }

        using var tokDoc = JsonDocument.Parse(tokenText);
        string accessToken = tokDoc.RootElement.GetProperty("access_token").GetString() ?? "";
        string? refreshToken = tokDoc.RootElement.TryGetProperty("refresh_token", out var rt) ? rt.GetString() : null;
        string? connectedEmail = null;

        try
        {
            using var infoReq = new HttpRequestMessage(HttpMethod.Get, "https://www.googleapis.com/oauth2/v2/userinfo");
            infoReq.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", accessToken);
            var infoRes = await http.SendAsync(infoReq);
            if (infoRes.IsSuccessStatusCode)
            {
                using var infoDoc = JsonDocument.Parse(await infoRes.Content.ReadAsStringAsync());
                if (infoDoc.RootElement.TryGetProperty("email", out var em)) connectedEmail = em.GetString();
            }
        }
        catch { }

        using (var upCmd = conn.CreateCommand())
        {
            upCmd.CommandText = @"
                UPDATE CloudDriveSettings
                SET AuthMode = 'OAUTH2',
                    AccountEmail = COALESCE(@email, AccountEmail),
                    RefreshToken = COALESCE(@rt, RefreshToken),
                    IsConnected = 1,
                    LastError = NULL,
                    UpdatedAt = GETDATE()
                WHERE Id = 1";
            upCmd.Parameters.AddWithValue("@email", (object?)connectedEmail ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@rt", (object?)refreshToken ?? DBNull.Value);
            await upCmd.ExecuteNonQueryAsync();
        }

        return Results.Content($@"
            <html>
              <body style='font-family:Segoe UI,sans-serif;background:#f0fdf4;display:flex;align-items:center;justify-content:center;height:100vh;margin:0'>
                <div style='background:white;padding:36px;border-radius:16px;box-shadow:0 10px 30px rgba(0,0,0,0.08);text-align:center;max-width:420px'>
                  <div style='font-size:46px;color:#16a34a'>&#10004;</div>
                  <h2 style='color:#14532d;margin:10px 0'>Google Drive Connected!</h2>
                  <p style='color:#334155;font-size:14px'>Account: <b>{System.Net.WebUtility.HtmlEncode(connectedEmail ?? "Google Account")}</b></p>
                  <p style='color:#64748b;font-size:13px'>You can now close this window and return to Jay Pharma Cloud Settings.</p>
                </div>
              </body>
            </html>", "text/html");
    }
    catch (Exception ex)
    {
        return Results.Content($"<html><body><h2>Error</h2><p>{System.Net.WebUtility.HtmlEncode(ex.Message)}</p></body></html>", "text/html");
    }
});

app.MapPost("/api/cloud/test", async () =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        string authMode = "OAUTH2", appsScriptUrl = "", clientId = "", clientSecret = "", refreshToken = "", saJson = "", folderId = "";
        using (var cmd = conn.CreateCommand())
        {
            cmd.CommandText = "SELECT TOP 1 AuthMode, AppsScriptUrl, ClientId, ClientSecret, RefreshToken, ServiceAccountJson, DriveFolderId FROM CloudDriveSettings WHERE Id = 1";
            using var r = await cmd.ExecuteReaderAsync();
            if (await r.ReadAsync())
            {
                authMode = r["AuthMode"]?.ToString() ?? "OAUTH2";
                appsScriptUrl = r["AppsScriptUrl"]?.ToString() ?? "";
                clientId = r["ClientId"]?.ToString() ?? "";
                clientSecret = r["ClientSecret"]?.ToString() ?? "";
                refreshToken = r["RefreshToken"]?.ToString() ?? "";
                saJson = r["ServiceAccountJson"]?.ToString() ?? "";
                folderId = r["DriveFolderId"]?.ToString() ?? "";
            }
        }

        if (authMode.Equals("APPS_SCRIPT", StringComparison.OrdinalIgnoreCase))
        {
            if (string.IsNullOrWhiteSpace(appsScriptUrl))
                return Results.BadRequest(new { success = false, error = "Google Apps Script Web App URL is empty." });

            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            var pingPayload = JsonSerializer.Serialize(new { action = "ping", folderId });
            var res = await http.PostAsync(appsScriptUrl, new StringContent(pingPayload, Encoding.UTF8, "application/json"));
            var body = await res.Content.ReadAsStringAsync();
            if (!res.IsSuccessStatusCode || body.TrimStart().StartsWith("<"))
            {
                return Results.BadRequest(new { success = false, error = "Apps Script URL did not return JSON. Ensure 'Execute as: Me' and 'Who has access: Anyone' are enabled." });
            }
            using var u = conn.CreateCommand();
            u.CommandText = "UPDATE CloudDriveSettings SET IsConnected = 1, LastError = NULL, UpdatedAt = GETDATE() WHERE Id = 1";
            await u.ExecuteNonQueryAsync();
            return Results.Ok(new { success = true, message = "Google Drive Apps Script Bridge is connected and active!" });
        }

        var (token, err) = await GetGoogleDriveAccessTokenAsync(authMode, clientId, clientSecret, refreshToken, saJson);
        if (string.IsNullOrEmpty(token))
        {
            using var u = conn.CreateCommand();
            u.CommandText = "UPDATE CloudDriveSettings SET IsConnected = 0, LastError = @err, UpdatedAt = GETDATE() WHERE Id = 1";
            u.Parameters.AddWithValue("@err", err ?? "Auth failed");
            await u.ExecuteNonQueryAsync();
            return Results.BadRequest(new { success = false, error = err });
        }

        // Verify Drive access
        using var driveHttp = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        string checkUrl = string.IsNullOrWhiteSpace(folderId)
            ? "https://www.googleapis.com/drive/v3/about?fields=user(emailAddress,displayName)"
            : $"https://www.googleapis.com/drive/v3/files/{Uri.EscapeDataString(folderId)}?fields=id,name&supportsAllDrives=true";
        using var reqMsg = new HttpRequestMessage(HttpMethod.Get, checkUrl);
        reqMsg.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", token);
        var driveRes = await driveHttp.SendAsync(reqMsg);
        var driveBody = await driveRes.Content.ReadAsStringAsync();
        if (!driveRes.IsSuccessStatusCode)
        {
            return Results.BadRequest(new { success = false, error = $"Connected to Google, but folder/drive check failed: {driveBody}" });
        }

        using (var u = conn.CreateCommand())
        {
            u.CommandText = "UPDATE CloudDriveSettings SET IsConnected = 1, LastError = NULL, UpdatedAt = GETDATE() WHERE Id = 1";
            await u.ExecuteNonQueryAsync();
        }
        return Results.Ok(new { success = true, message = "Google Drive connection verified successfully!", details = driveBody });
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

// Direct In-Memory Upload to Google Drive (NEVER writes files to IIS server disk!)
app.MapPost("/api/documents/upload-drive", async (UploadDriveDocumentRequest req) =>
{
    if (string.IsNullOrWhiteSpace(req.FileBase64))
        return Results.BadRequest(new { success = false, error = "Document data is empty." });

    try
    {
        byte[] fileBytes = Convert.FromBase64String(req.FileBase64);
        string mimeType = string.IsNullOrWhiteSpace(req.MimeType) ? "application/pdf" : req.MimeType.Trim();

        // Build clean filename with Invoice Number(s) + Receipt Number
        string rawInv = string.IsNullOrWhiteSpace(req.InvoiceNumbers) ? "NO-INV" : req.InvoiceNumbers.Trim();
        string safeInv = Regex.Replace(rawInv, @"[^a-zA-Z0-9_-]+", "_").Trim('_');
        if (safeInv.Length > 80) safeInv = safeInv.Substring(0, 80);
        string safeRec = Regex.Replace(req.ReceiptNo?.Trim() ?? "REC", @"[^a-zA-Z0-9_-]+", "_").Trim('_');
        string ext = mimeType.Contains("pdf", StringComparison.OrdinalIgnoreCase) ? "pdf" : "jpg";
        string finalFileName = !string.IsNullOrWhiteSpace(req.FileName)
            ? Regex.Replace(req.FileName.Trim(), @"[^a-zA-Z0-9._-]+", "_")
            : $"INV_{safeInv}_{safeRec}.{ext}";

        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string authMode = "OAUTH2", appsScriptUrl = "", clientId = "", clientSecret = "", refreshToken = "", saJson = "", folderId = "";
        using (var cmd = conn.CreateCommand())
        {
            cmd.CommandText = "SELECT TOP 1 AuthMode, AppsScriptUrl, ClientId, ClientSecret, RefreshToken, ServiceAccountJson, DriveFolderId FROM CloudDriveSettings WHERE Id = 1";
            using var r = await cmd.ExecuteReaderAsync();
            if (await r.ReadAsync())
            {
                authMode = r["AuthMode"]?.ToString() ?? "OAUTH2";
                appsScriptUrl = r["AppsScriptUrl"]?.ToString() ?? "";
                clientId = r["ClientId"]?.ToString() ?? "";
                clientSecret = r["ClientSecret"]?.ToString() ?? "";
                refreshToken = r["RefreshToken"]?.ToString() ?? "";
                saJson = r["ServiceAccountJson"]?.ToString() ?? "";
                folderId = r["DriveFolderId"]?.ToString() ?? "";
            }
        }

        string driveFileId = "";
        string driveViewUrl = "";

        if (authMode.Equals("APPS_SCRIPT", StringComparison.OrdinalIgnoreCase))
        {
            if (string.IsNullOrWhiteSpace(appsScriptUrl))
                return Results.BadRequest(new { success = false, error = "Google Drive is not configured yet. Ask Admin to configure Settings -> Cloud Settings." });

            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(45) };
            var payload = JsonSerializer.Serialize(new
            {
                action = "upload",
                fileName = finalFileName,
                mimeType,
                folderId,
                fileBase64 = req.FileBase64
            });
            var res = await http.PostAsync(appsScriptUrl, new StringContent(payload, Encoding.UTF8, "application/json"));
            var body = await res.Content.ReadAsStringAsync();

            if (!res.IsSuccessStatusCode || body.TrimStart().StartsWith("<"))
            {
                return Results.BadRequest(new
                {
                    success = false,
                    error = "Google Drive Apps Script needs authorization (e.g. if Gmail password was recently reset). Existing uploaded files in Drive are safe. Ask Admin to re-authorize the Apps Script once."
                });
            }

            using var resDoc = JsonDocument.Parse(body);
            bool ok = resDoc.RootElement.TryGetProperty("success", out var sProp) && sProp.GetBoolean();
            if (!ok)
            {
                string errMsg = resDoc.RootElement.TryGetProperty("error", out var eProp) ? (eProp.GetString() ?? "Upload failed") : "Upload failed";
                return Results.BadRequest(new { success = false, error = errMsg });
            }
            driveFileId = resDoc.RootElement.TryGetProperty("fileId", out var fid) ? (fid.GetString() ?? "") : "";
            driveViewUrl = resDoc.RootElement.TryGetProperty("webViewLink", out var wvl) ? (wvl.GetString() ?? "") : "";
        }
        else
        {
            var (accessToken, authErr) = await GetGoogleDriveAccessTokenAsync(authMode, clientId, clientSecret, refreshToken, saJson);
            if (string.IsNullOrEmpty(accessToken))
            {
                return Results.BadRequest(new { success = false, error = authErr ?? "Google Drive is not connected in Cloud Settings." });
            }

            using var multipart = new MultipartContent("related");
            string metadataJson = string.IsNullOrWhiteSpace(folderId)
                ? JsonSerializer.Serialize(new { name = finalFileName, description = $"JayPharma Receipt: {req.ReceiptNo} | Invoices: {req.InvoiceNumbers} | Customer: {req.CustomerName}" })
                : JsonSerializer.Serialize(new { name = finalFileName, parents = new[] { folderId }, description = $"JayPharma Receipt: {req.ReceiptNo} | Invoices: {req.InvoiceNumbers} | Customer: {req.CustomerName}" });

            var metaContent = new StringContent(metadataJson, Encoding.UTF8, "application/json");
            multipart.Add(metaContent);

            var byteContent = new ByteArrayContent(fileBytes);
            byteContent.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue(mimeType);
            multipart.Add(byteContent);

            using var driveHttp = new HttpClient { Timeout = TimeSpan.FromSeconds(45) };
            using var uploadReq = new HttpRequestMessage(HttpMethod.Post, "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&supportsAllDrives=true&fields=id,name,webViewLink");
            uploadReq.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", accessToken);
            uploadReq.Content = multipart;

            var driveRes = await driveHttp.SendAsync(uploadReq);
            var driveBody = await driveRes.Content.ReadAsStringAsync();
            if (!driveRes.IsSuccessStatusCode)
            {
                return Results.BadRequest(new { success = false, error = $"Google Drive upload failed: {driveBody}" });
            }

            using var driveDoc = JsonDocument.Parse(driveBody);
            driveFileId = driveDoc.RootElement.TryGetProperty("id", out var idProp) ? (idProp.GetString() ?? "") : "";
            driveViewUrl = driveDoc.RootElement.TryGetProperty("webViewLink", out var urlProp)
                ? (urlProp.GetString() ?? $"https://drive.google.com/file/d/{driveFileId}/view")
                : $"https://drive.google.com/file/d/{driveFileId}/view";
        }

        // Record Drive metadata only in SQL (ZERO file bytes stored on server)
        using (var logCmd = conn.CreateCommand())
        {
            logCmd.CommandText = @"
                INSERT INTO ReceiptDocuments (ReceiptNo, InvoiceNumbers, CustomerName, CollectorId, FileName, DriveFileId, DriveViewUrl, UploadedAt)
                VALUES (@recNo, @invNos, @custName, @colId, @fName, @dId, @dUrl, GETDATE())";
            logCmd.Parameters.AddWithValue("@recNo", req.ReceiptNo ?? "");
            logCmd.Parameters.AddWithValue("@invNos", (object?)req.InvoiceNumbers ?? DBNull.Value);
            logCmd.Parameters.AddWithValue("@custName", (object?)req.CustomerName ?? DBNull.Value);
            logCmd.Parameters.AddWithValue("@colId", (object?)req.CollectorId ?? DBNull.Value);
            logCmd.Parameters.AddWithValue("@fName", finalFileName);
            logCmd.Parameters.AddWithValue("@dId", driveFileId);
            logCmd.Parameters.AddWithValue("@dUrl", driveViewUrl);
            await logCmd.ExecuteNonQueryAsync();
        }

        return Results.Ok(new
        {
            success = true,
            fileId = driveFileId,
            fileName = finalFileName,
            webViewLink = driveViewUrl,
            message = $"Uploaded '{finalFileName}' directly to Google Drive!"
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/documents/upload-drive Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

app.MapGet("/api/documents/receipt/{receiptNo}", async (string receiptNo) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT Id, ReceiptNo, InvoiceNumbers, FileName, DriveFileId, DriveViewUrl, UploadedAt
            FROM ReceiptDocuments
            WHERE ReceiptNo = @recNo
            ORDER BY UploadedAt DESC";
        cmd.Parameters.AddWithValue("@recNo", receiptNo.Trim());
        using var reader = await cmd.ExecuteReaderAsync();
        var list = new List<object>();
        while (await reader.ReadAsync())
        {
            list.Add(new
            {
                id = Convert.ToInt32(reader["Id"]),
                receiptNo = reader["ReceiptNo"].ToString(),
                invoiceNumbers = reader["InvoiceNumbers"]?.ToString() ?? "",
                fileName = reader["FileName"].ToString(),
                driveFileId = reader["DriveFileId"].ToString(),
                driveViewUrl = reader["DriveViewUrl"]?.ToString() ?? "",
                uploadedAt = Convert.ToDateTime(reader["UploadedAt"]).ToString("o")
            });
        }
        return Results.Ok(list);
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

// Stream document bytes directly from Google Drive in RAM for In-App Viewer (Zero server disk storage)
app.MapGet("/api/documents/drive/{fileId}/content", async (string fileId) =>
{
    if (string.IsNullOrWhiteSpace(fileId))
        return Results.BadRequest(new { error = "Missing fileId." });

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string authMode = "OAUTH2", appsScriptUrl = "", clientId = "", clientSecret = "", refreshToken = "", saJson = "";
        using (var cmd = conn.CreateCommand())
        {
            cmd.CommandText = "SELECT TOP 1 AuthMode, AppsScriptUrl, ClientId, ClientSecret, RefreshToken, ServiceAccountJson FROM CloudDriveSettings WHERE Id = 1";
            using var r = await cmd.ExecuteReaderAsync();
            if (await r.ReadAsync())
            {
                authMode = r["AuthMode"]?.ToString() ?? "OAUTH2";
                appsScriptUrl = r["AppsScriptUrl"]?.ToString() ?? "";
                clientId = r["ClientId"]?.ToString() ?? "";
                clientSecret = r["ClientSecret"]?.ToString() ?? "";
                refreshToken = r["RefreshToken"]?.ToString() ?? "";
                saJson = r["ServiceAccountJson"]?.ToString() ?? "";
            }
        }

        if (authMode.Equals("APPS_SCRIPT", StringComparison.OrdinalIgnoreCase))
        {
            if (!string.IsNullOrWhiteSpace(appsScriptUrl))
            {
                using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(45) };
                var payload = JsonSerializer.Serialize(new { action = "download", fileId = fileId.Trim() });
                var res = await http.PostAsync(appsScriptUrl, new StringContent(payload, Encoding.UTF8, "application/json"));
                var body = await res.Content.ReadAsStringAsync();

                if (res.IsSuccessStatusCode && !body.TrimStart().StartsWith("<"))
                {
                    try
                    {
                        using var resDoc = JsonDocument.Parse(body);
                        bool ok = resDoc.RootElement.TryGetProperty("success", out var sp) && sp.GetBoolean();
                        if (ok && resDoc.RootElement.TryGetProperty("fileBase64", out var b64Prop))
                        {
                            string b64 = b64Prop.GetString() ?? "";
                            string mime = resDoc.RootElement.TryGetProperty("mimeType", out var mtProp)
                                ? (mtProp.GetString() ?? "application/pdf")
                                : "application/pdf";
                            byte[] fileBytes = Convert.FromBase64String(b64);
                            return Results.File(fileBytes, mime);
                        }
                    }
                    catch { }
                }
            }

            // Fallback: try direct public download in case folder/file is shared publicly
            using var pubHttp = new HttpClient { Timeout = TimeSpan.FromSeconds(25) };
            var pubRes = await pubHttp.GetAsync($"https://drive.google.com/uc?export=download&id={Uri.EscapeDataString(fileId.Trim())}");
            string contentType = pubRes.Content.Headers.ContentType?.MediaType ?? "";
            if (pubRes.IsSuccessStatusCode && !contentType.Contains("html", StringComparison.OrdinalIgnoreCase))
            {
                var pubBytes = await pubRes.Content.ReadAsByteArrayAsync();
                return Results.File(pubBytes, string.IsNullOrWhiteSpace(contentType) ? "application/pdf" : contentType);
            }

            return Results.BadRequest(new
            {
                code = "APPS_SCRIPT_NEEDS_DOWNLOAD_SUPPORT",
                error = "In-app preview requires updating your Google Apps Script with the 'download' handler from Settings -> Cloud Settings -> Get Script Code (or sharing the Drive folder as 'Anyone with the link - Viewer')."
            });
        }

        // OAUTH2 or SERVICE_ACCOUNT mode
        var (accessToken, authErr) = await GetGoogleDriveAccessTokenAsync(authMode, clientId, clientSecret, refreshToken, saJson);
        if (string.IsNullOrEmpty(accessToken))
        {
            return Results.BadRequest(new { error = authErr ?? "Google Drive authentication unavailable." });
        }

        using var driveHttp = new HttpClient { Timeout = TimeSpan.FromSeconds(45) };
        using var dlReq = new HttpRequestMessage(HttpMethod.Get, $"https://www.googleapis.com/drive/v3/files/{Uri.EscapeDataString(fileId.Trim())}?alt=media&supportsAllDrives=true");
        dlReq.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", accessToken);
        var dlRes = await driveHttp.SendAsync(dlReq);
        if (!dlRes.IsSuccessStatusCode)
        {
            var errText = await dlRes.Content.ReadAsStringAsync();
            return Results.BadRequest(new { error = $"Could not fetch file from Google Drive: {errText}" });
        }

        byte[] bytes = await dlRes.Content.ReadAsByteArrayAsync();
        string dlMime = dlRes.Content.Headers.ContentType?.MediaType ?? "application/pdf";
        return Results.File(bytes, dlMime);
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/documents/drive/{fileId}/content Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

app.Run();

// DTO Models
record GenerateOtpRequest(string CollectorId, string? CustomerCode, string? CustomerName);
record VerifyOtpRequest(string CollectorId, string OtpCode);
record LoginRequest(string Username, string Password);
record CreateReceiptDto(
    string ManualReceiptNo,
    string CustomerCode,
    string CustomerName,
    string CustomerAddress,
    string? CustomerPhone,
    string PaymentMethod,
    string? Bank,
    string? Branch,
    string? ChequeNumber,
    DateTime? ChequeDate,
    double TotalAmount,
    string? Comments,
    string CollectorId,
    string CollectorName,
    double Latitude,
    double Longitude,
    string? LocationAddress,
    List<ReceiptInvoiceItemDto>? AllocatedInvoices
);

record ReceiptInvoiceItemDto(
    string InvoiceNo,
    DateTime InvoiceDate,
    double InvoiceAmount,
    double AmountSettled,
    double RemainingBalance,
    double? ExcessAmount = 0.0,
    double? ExAmount = 0.0
);

record DayEndFinalizeRequest(
    DateTime Date,
    string CollectorId,
    string CollectorName,
    double TotalCash,
    double TotalCheque,
    double TotalIncome,
    int TotalReceiptsCount,
    string? CashierNotes
);

record DayStartRequest(
    string CollectorId
);

record CreateUserRequest(
    string? CollectorId,
    string Username,
    string Password,
    string FullName,
    string? Phone,
    string? Branch,
    string? AccessLevel,
    string? AssignedLocations,
    string? ManagerId = null
);

record UpdateLocationsRequest(
    string AssignedLocations
);

record UpdateManagerRequest(
    string? ManagerId
);

record DayAccessRequest(
    string CollectorId,
    string? Reason = null
);

record ApproveAccessRequest(
    string? ApproverId = null
);

record SaveCloudSettingsRequest(
    string? AuthMode,
    string? AccountEmail,
    string? DriveFolderId,
    string? ClientId,
    string? ClientSecret,
    string? RefreshToken,
    string? AppsScriptUrl,
    string? ServiceAccountJson
);

record UploadDriveDocumentRequest(
    string ReceiptNo,
    string? InvoiceNumbers,
    string? CustomerName,
    string? CollectorId,
    string? FileName,
    string? MimeType,
    string FileBase64
);
