using System.Data;
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using ClosedXML.Excel;
using Microsoft.Data.SqlClient;
using Microsoft.Extensions.Caching.Memory;
using UglyToad.PdfPig;
using UglyToad.PdfPig.Content;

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
            IF NOT EXISTS (SELECT * FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'ReceiptReprintRequests')
            BEGIN
                CREATE TABLE ReceiptReprintRequests (
                    Id INT IDENTITY(1,1) PRIMARY KEY,
                    ReceiptNo NVARCHAR(60) NOT NULL,
                    CustomerName NVARCHAR(200) NULL,
                    ReceiptAmount DECIMAL(18,2) NOT NULL DEFAULT 0,
                    CopyMode NVARCHAR(30) NOT NULL DEFAULT 'all',
                    Reason NVARCHAR(300) NULL,
                    CollectorId NVARCHAR(50) NOT NULL,
                    CollectorName NVARCHAR(120) NULL,
                    ManagerId NVARCHAR(50) NULL,
                    ManagerName NVARCHAR(120) NULL,
                    Status NVARCHAR(20) NOT NULL DEFAULT 'PENDING',
                    CreatedAt DATETIME NOT NULL DEFAULT GETDATE(),
                    ApprovedAt DATETIME NULL,
                    ApprovedBy NVARCHAR(80) NULL,
                    ConsumedAt DATETIME NULL
                );
            END;
            IF NOT EXISTS (SELECT * FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'StatementPrintRequests')
            BEGIN
                CREATE TABLE StatementPrintRequests (
                    Id INT IDENTITY(1,1) PRIMARY KEY,
                    CustomerCode NVARCHAR(60) NOT NULL,
                    CustomerName NVARCHAR(200) NULL,
                    Reason NVARCHAR(300) NULL,
                    CollectorId NVARCHAR(50) NOT NULL,
                    CollectorName NVARCHAR(120) NULL,
                    ManagerId NVARCHAR(50) NULL,
                    ManagerName NVARCHAR(120) NULL,
                    Status NVARCHAR(20) NOT NULL DEFAULT 'PENDING',
                    CreatedAt DATETIME NOT NULL DEFAULT GETDATE(),
                    ApprovedAt DATETIME NULL,
                    ApprovedBy NVARCHAR(80) NULL,
                    ConsumedAt DATETIME NULL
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
            END;
            IF NOT EXISTS (SELECT * FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'DeliveryTruckSheets')
            BEGIN
                CREATE TABLE DeliveryTruckSheets (
                    Id INT IDENTITY(1,1) PRIMARY KEY,
                    SheetCode NVARCHAR(60) NOT NULL,
                    DeliveryDate DATE NOT NULL,
                    DriverName NVARCHAR(120) NULL,
                    CollectorId NVARCHAR(50) NULL,
                    CollectorName NVARCHAR(120) NOT NULL,
                    RouteName NVARCHAR(120) NULL,
                    VehicleNumber NVARCHAR(60) NULL,
                    TotalOutlets INT NOT NULL DEFAULT 0,
                    TotalOrders INT NOT NULL DEFAULT 0,
                    TotalValue DECIMAL(18,2) NOT NULL DEFAULT 0,
                    SourceFileName NVARCHAR(260) NULL,
                    UploadedBy NVARCHAR(80) NULL,
                    CreatedAt DATETIME NOT NULL DEFAULT GETDATE()
                );
            END;
            IF NOT EXISTS (SELECT * FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'DeliveryAssignments')
            BEGIN
                CREATE TABLE DeliveryAssignments (
                    Id INT IDENTITY(1,1) PRIMARY KEY,
                    TruckSheetId INT NOT NULL,
                    RowNo INT NOT NULL DEFAULT 0,
                    InvoiceNo NVARCHAR(80) NOT NULL,
                    CustomerCode NVARCHAR(60) NULL,
                    CustomerName NVARCHAR(200) NOT NULL,
                    Remarks NVARCHAR(250) NULL,
                    Town NVARCHAR(120) NULL,
                    InvoiceAmount DECIMAL(18,2) NOT NULL DEFAULT 0,
                    CollectorId NVARCHAR(50) NULL,
                    CollectorName NVARCHAR(120) NOT NULL,
                    DeliveryDate DATE NOT NULL,
                    DeliveryStatus NVARCHAR(40) NOT NULL DEFAULT 'AWAITING_ACTION',
                    VerificationStatus NVARCHAR(40) NOT NULL DEFAULT 'PENDING',
                    OcrDetectedInvoiceNo NVARCHAR(120) NULL,
                    DriveFileId NVARCHAR(200) NULL,
                    DriveFileName NVARCHAR(260) NULL,
                    DriveViewUrl NVARCHAR(500) NULL,
                    StatusNotes NVARCHAR(500) NULL,
                    ExceptionReason NVARCHAR(500) NULL,
                    AuthorizedBy NVARCHAR(80) NULL,
                    UpdatedAt DATETIME NOT NULL DEFAULT GETDATE(),
                    UploadedAt DATETIME NULL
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

// Permanently delete a user (no OTP required)
app.MapDelete("/api/users/{id}", async (string id, IMemoryCache cache) =>
{
    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();

    // Unlink any collectors referencing this user as their supervisor/manager
    using (var unlinkCmd = conn.CreateCommand())
    {
        unlinkCmd.CommandText = "UPDATE Collectors SET ManagerId = NULL WHERE ManagerId = @id";
        unlinkCmd.Parameters.AddWithValue("@id", id);
        await unlinkCmd.ExecuteNonQueryAsync();
    }

    using var cmd = conn.CreateCommand();
    cmd.CommandText = "DELETE FROM Collectors WHERE CollectorId = @id";
    cmd.Parameters.AddWithValue("@id", id);
    int affected = await cmd.ExecuteNonQueryAsync();

    if (affected == 0)
    {
        return Results.NotFound(new { success = false, error = "User not found." });
    }

    cache.Remove("users_all");
    return Results.Ok(new { success = true, message = "User deleted successfully." });
});

// Activate / Deactivate a user (no OTP required)
app.MapPut("/api/users/{id}/status", async (string id, IMemoryCache cache) =>
{
    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    using var cmd = conn.CreateCommand();
    cmd.CommandText = "UPDATE Collectors SET IsActive = CASE WHEN IsActive = 1 THEN 0 ELSE 1 END WHERE CollectorId = @id";
    cmd.Parameters.AddWithValue("@id", id);
    int affected = await cmd.ExecuteNonQueryAsync();

    if (affected == 0)
    {
        return Results.NotFound(new { success = false, error = "User not found." });
    }

    cache.Remove("users_all");
    return Results.Ok(new { success = true, message = "User status updated successfully." });
});

// Change user password (no OTP required)
app.MapPut("/api/users/{id}/password", async (string id, UpdatePasswordRequest req, IMemoryCache cache) =>
{
    if (string.IsNullOrWhiteSpace(req.Password) || req.Password.Trim().Length < 4)
    {
        return Results.BadRequest(new { success = false, error = "Password must be at least 4 characters." });
    }

    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    using var cmd = conn.CreateCommand();
    cmd.CommandText = "UPDATE Collectors SET PasswordHash = @p WHERE CollectorId = @id";
    cmd.Parameters.AddWithValue("@p", req.Password.Trim());
    cmd.Parameters.AddWithValue("@id", id);
    int affected = await cmd.ExecuteNonQueryAsync();

    if (affected == 0)
    {
        return Results.NotFound(new { success = false, error = "User not found." });
    }

    cache.Remove("users_all");
    return Results.Ok(new { success = true, message = "Password updated successfully." });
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

        // Lookup actual DeliveryDate from DeliveryAssignments (Truck Sheet) so invoice age = delivery age
        var deliveryDatesByInv = new Dictionary<string, DateTime>(StringComparer.OrdinalIgnoreCase);
        using (var delConn = new SqlConnection(connectionString))
        {
            await delConn.OpenAsync();
            using var delCmd = delConn.CreateCommand();
            delCmd.CommandText = "SELECT InvoiceNo, MAX(DeliveryDate) AS DeliveryDate FROM DeliveryAssignments WHERE DeliveryStatus NOT IN ('NOT_DELIVERED', 'REMOVED_BY_ADMIN') GROUP BY InvoiceNo";
            using var delReader = await delCmd.ExecuteReaderAsync();
            while (await delReader.ReadAsync())
            {
                var dInv = delReader["InvoiceNo"]?.ToString()?.Trim();
                if (!string.IsNullOrEmpty(dInv) && delReader["DeliveryDate"] != DBNull.Value)
                {
                    deliveryDatesByInv[dInv] = Convert.ToDateTime(delReader["DeliveryDate"]);
                }
            }
        }

        var list = new List<object>();
        using var reader = await cmd.ExecuteReaderAsync();
        while (await reader.ReadAsync())
        {
            var invNoStr = reader["InvNo"].ToString()?.Trim() ?? "";
            var invDate = Convert.ToDateTime(reader["Date"]);
            var delDate = deliveryDatesByInv.TryGetValue(invNoStr, out var foundDelDate) ? foundDelDate : invDate;
            var ageDays = (DateTime.Now.Date - delDate.Date).Days;

            list.Add(new
            {
                invoiceNo = invNoStr,
                customerCode = code,
                invoiceDate = invDate.ToString("yyyy-MM-dd"),
                deliveryDate = delDate.ToString("yyyy-MM-dd"),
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

    int maxNum = 0;
    var prefixRegex = new Regex($@"^{Regex.Escape(p)}(\d+)$", RegexOptions.IgnoreCase);
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT ManualReceiptNo FROM Receipts";
        using var reader = await cmd.ExecuteReaderAsync();
        while (await reader.ReadAsync())
        {
            var raw = (reader["ManualReceiptNo"].ToString() ?? "").Trim();
            var match = prefixRegex.Match(raw);
            if (match.Success && int.TryParse(match.Groups[1].Value, out int n) && n > maxNum)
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
            var raw = (erpReader["Other1"].ToString() ?? "").Trim();
            var match = prefixRegex.Match(raw);
            if (match.Success && int.TryParse(match.Groups[1].Value, out int n) && n > maxNum)
                maxNum = n;
        }
    }
    catch { }

    int nextNum = maxNum + 1;
    string formatted = $"{p}{nextNum.ToString().PadLeft(3, '0')}";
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

// Shared helpers for single and atomic multi-cheque batch receipt creation
static async Task InsertReceiptInTransactionAsync(SqlConnection conn, SqlTransaction tx, CreateReceiptDto dto)
{
    // Ensure Collector & Customer exist in JayPharmaApp (to satisfy FK constraints)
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

    // Insert Receipt Header in JayPharmaApp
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

    // Insert Allocated Invoices in JayPharmaApp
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

    // Record Audit Log in JayPharmaApp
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
}

static async Task SyncReceiptToMainErpAsync(SqlConnection erpConn, CreateReceiptDto dto)
{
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

    // ChequeBranch: only populated for Cheque payments; empty for Cash payments
    bool isChequePayment = string.Equals(dto.PaymentMethod?.Trim(), "cheque", StringComparison.OrdinalIgnoreCase);
    string resolvedBranch = isChequePayment
        ? (!string.IsNullOrWhiteSpace(dto.Branch)
            ? dto.Branch.Trim()
            : (resolvedLocation.Length > 100 ? resolvedLocation.Substring(0, 100) : resolvedLocation))
        : "";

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

                // Write to AppInvoice in Main ERP (DO NOT TOUCH dbo.Invoice!)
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

// 6. Record Customer Payment & Generate Receipt (Realtime in Both Databases)
app.MapPost("/api/receipts", async (CreateReceiptDto dto, IMemoryCache cache) =>
{
    Console.WriteLine($"[POST /api/receipts] Incoming receipt: '{dto.ManualReceiptNo}', Method: '{dto.PaymentMethod}', Amount: Rs. {dto.TotalAmount}, Customer: '{dto.CustomerCode}'");

    if (string.IsNullOrWhiteSpace(dto.ManualReceiptNo))
        return Results.BadRequest(new { success = false, error = "Manual receipt number is required." });

    if (dto.TotalAmount <= 0)
        return Results.BadRequest(new { success = false, error = "Receipt amount must be greater than Rs. 0.00." });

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
                return Results.BadRequest(new { success = false, error = $"Manual receipt number '{dto.ManualReceiptNo}' is already used. Must be unique." });
            }
        }

        await InsertReceiptInTransactionAsync(conn, tx, dto);
        tx.Commit();

        // Realtime Sync to Main ERP (after commit so ERP glitches never lose committed receipts)
        try
        {
            var mainErpConnStr = await GetMainErpConnectionStringAsync();
            using var erpConn = new SqlConnection(mainErpConnStr);
            await erpConn.OpenAsync();
            await SyncReceiptToMainErpAsync(erpConn, dto);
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

// 6a. Atomic Multi-Cheque Batch Receipt Creation (all-or-nothing in a single SQL transaction)
app.MapPost("/api/receipts/batch", async (CreateReceiptBatchDto req, IMemoryCache cache) =>
{
    if (req.Receipts == null || req.Receipts.Count == 0)
        return Results.BadRequest(new { success = false, error = "Batch contains no receipts." });

    var seenNos = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    foreach (var dto in req.Receipts)
    {
        if (string.IsNullOrWhiteSpace(dto.ManualReceiptNo))
            return Results.BadRequest(new { success = false, error = "Every receipt in the batch must have a manual receipt number." });

        if (dto.TotalAmount <= 0)
            return Results.BadRequest(new { success = false, error = $"Receipt '{dto.ManualReceiptNo.Trim()}' amount must be greater than Rs. 0.00." });

        var normNo = dto.ManualReceiptNo.Trim();
        if (!seenNos.Add(normNo))
            return Results.BadRequest(new { success = false, error = $"Duplicate receipt number '{normNo}' in batch. Each cheque requires a unique receipt number." });
    }

    Console.WriteLine($"[POST /api/receipts/batch] Incoming batch of {req.Receipts.Count} receipts: {string.Join(", ", req.Receipts.Select(r => r.ManualReceiptNo.Trim()))}");

    using var conn = new SqlConnection(connectionString);
    await conn.OpenAsync();
    using var tx = conn.BeginTransaction();

    try
    {
        foreach (var dto in req.Receipts)
        {
            using var checkCmd = conn.CreateCommand();
            checkCmd.Transaction = tx;
            checkCmd.CommandText = "SELECT COUNT(1) FROM Receipts WHERE UPPER(LTRIM(RTRIM(ManualReceiptNo))) = UPPER(@r)";
            checkCmd.Parameters.AddWithValue("@r", dto.ManualReceiptNo.Trim());
            int exists = Convert.ToInt32(await checkCmd.ExecuteScalarAsync());
            if (exists > 0)
            {
                tx.Rollback();
                Console.WriteLine($"[POST /api/receipts/batch REJECTED]: Receipt '{dto.ManualReceiptNo}' is already used!");
                return Results.BadRequest(new { success = false, error = $"Manual receipt number '{dto.ManualReceiptNo}' is already used. Must be unique." });
            }
        }

        foreach (var dto in req.Receipts)
        {
            await InsertReceiptInTransactionAsync(conn, tx, dto);
        }

        tx.Commit();

        // Realtime Sync to Main ERP (single connection after commit)
        try
        {
            var mainErpConnStr = await GetMainErpConnectionStringAsync();
            using var erpConn = new SqlConnection(mainErpConnStr);
            await erpConn.OpenAsync();
            foreach (var dto in req.Receipts)
            {
                await SyncReceiptToMainErpAsync(erpConn, dto);
            }
        }
        catch (Exception erpEx)
        {
            Console.WriteLine($"[Main ERP Batch Realtime Sync Warning]: {erpEx.Message}");
        }

        cache.Remove("customers_all");
        cache.Remove("receipts_all");
        return Results.Ok(new
        {
            success = true,
            count = req.Receipts.Count,
            receiptNos = req.Receipts.Select(r => r.ManualReceiptNo.Trim()).ToList(),
            message = $"{req.Receipts.Count} receipts recorded atomically."
        });
    }
    catch (Exception ex)
    {
        tx.Rollback();
        Console.WriteLine($"[POST /api/receipts/batch Error]: {ex.Message}");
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

            // ChequeBranch: only populated for Cheque payments; empty for Cash payments
            bool isChequePayment = string.Equals(r.PaymentMethod?.Trim(), "cheque", StringComparison.OrdinalIgnoreCase);
            string resolvedBranch = isChequePayment
                ? (!string.IsNullOrWhiteSpace(r.Branch)
                    ? r.Branch.Trim()
                    : (resolvedLocation.Length > 100 ? resolvedLocation.Substring(0, 100) : resolvedLocation))
                : "";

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

    // Expire any prior APPROVED or PENDING access requests so re-unlock strictly requires a fresh approval
    using (var expCmd = conn.CreateCommand())
    {
        expCmd.CommandText = @"
            UPDATE CollectorAccessRequests
            SET Status = 'EXPIRED'
            WHERE (LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId)))
                OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@origId))))
              AND Status IN ('APPROVED', 'PENDING')";
        expCmd.Parameters.AddWithValue("@cId", actualCollectorId);
        expCmd.Parameters.AddWithValue("@origId", req.CollectorId.Trim());
        await expCmd.ExecuteNonQueryAsync();
    }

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

        // 2. Expire any prior APPROVED requests so a new unlock request ALWAYS waits for fresh supervisor approval
        using (var expCmd = conn.CreateCommand())
        {
            expCmd.CommandText = @"
                UPDATE CollectorAccessRequests
                SET Status = 'EXPIRED'
                WHERE CollectorId = @cId AND Status = 'APPROVED'";
            expCmd.Parameters.AddWithValue("@cId", colId);
            await expCmd.ExecuteNonQueryAsync();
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
app.MapGet("/api/dayend/access-requests/status/{collectorId}", async (string collectorId, int? requestId) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string colId = collectorId.Trim();
        int? foundReqId = null;
        string status = "NONE";
        string managerName = "Management";
        DateTime? approvedAt = null;
        string? approvedBy = null;
        DateTime? createdAt = null;
        string resolvedCollectorId = colId;

        using (var cmd = conn.CreateCommand())
        {
            if (requestId.HasValue)
            {
                cmd.CommandText = @"
                    SELECT TOP 1 r.Id, r.CollectorId, r.ManagerName, r.Status, r.CreatedAt, r.ApprovedAt, r.ApprovedBy
                    FROM CollectorAccessRequests r
                    WHERE r.Id = @reqId";
                cmd.Parameters.AddWithValue("@reqId", requestId.Value);
            }
            else
            {
                cmd.CommandText = @"
                    SELECT TOP 1 r.Id, r.CollectorId, r.ManagerName, r.Status, r.CreatedAt, r.ApprovedAt, r.ApprovedBy
                    FROM CollectorAccessRequests r
                    WHERE (LOWER(LTRIM(RTRIM(r.CollectorId))) = LOWER(LTRIM(RTRIM(@cId)))
                       OR LOWER(LTRIM(RTRIM(r.CollectorId))) = LOWER('COL-' + LTRIM(RTRIM(@cId))))
                      AND r.RequestDate = CAST(GETDATE() AS DATE)
                      AND r.Status IN ('PENDING', 'APPROVED', 'REJECTED')
                    ORDER BY r.Id DESC";
                cmd.Parameters.AddWithValue("@cId", colId);
            }

            using var reader = await cmd.ExecuteReaderAsync();
            if (await reader.ReadAsync())
            {
                foundReqId = Convert.ToInt32(reader["Id"]);
                resolvedCollectorId = reader["CollectorId"]?.ToString() ?? colId;
                status = reader["Status"]?.ToString() ?? "PENDING";
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString()! : "Management";
                approvedAt = reader["ApprovedAt"] != DBNull.Value ? Convert.ToDateTime(reader["ApprovedAt"]) : null;
                approvedBy = reader["ApprovedBy"] != DBNull.Value ? reader["ApprovedBy"].ToString() : null;
                createdAt = Convert.ToDateTime(reader["CreatedAt"]);
            }
        }

        if (!foundReqId.HasValue)
        {
            return Results.Ok(new
            {
                hasRequest = false,
                status = "NONE",
                isApproved = false
            });
        }

        bool isApproved = status.Equals("APPROVED", StringComparison.OrdinalIgnoreCase);

        // Guard: if Day-End was finalized AFTER this approval, treat it as EXPIRED
        if (isApproved && approvedAt.HasValue)
        {
            using var finCmd = conn.CreateCommand();
            finCmd.CommandText = @"
                SELECT TOP 1 FinalizedAt
                FROM DayEndSummaries
                WHERE (LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@cId)))
                    OR LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(LTRIM(RTRIM(@origId))))
                  AND SummaryDate = CAST(GETDATE() AS DATE)
                  AND IsFinalized = 1
                ORDER BY Id DESC";
            finCmd.Parameters.AddWithValue("@cId", resolvedCollectorId);
            finCmd.Parameters.AddWithValue("@origId", colId);
            var finVal = await finCmd.ExecuteScalarAsync();
            if (finVal != null && finVal != DBNull.Value && Convert.ToDateTime(finVal) > approvedAt.Value)
            {
                isApproved = false;
                status = "EXPIRED";
            }
        }

        return Results.Ok(new
        {
            hasRequest = true,
            requestId = foundReqId.Value,
            status,
            isApproved,
            managerName,
            approvedAt = approvedAt?.ToString("o"),
            approvedBy,
            createdAt = createdAt?.ToString("o")
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/dayend/access-requests/status Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7e-2. Consume One-Time Day-Start Access Approval
app.MapPost("/api/dayend/access-requests/{id:int}/consume", async (int id) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE CollectorAccessRequests
            SET Status = 'CONSUMED'
            WHERE Id = @id AND Status = 'APPROVED'";
        cmd.Parameters.AddWithValue("@id", id);
        await cmd.ExecuteNonQueryAsync();
        return Results.Ok(new { success = true });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/dayend/access-requests/{id}/consume Error]: {ex.Message}");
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

// 7i. Request Receipt Reprint Approval from Assigned Supervisor
app.MapPost("/api/receipts/reprint-requests", async (CreateReprintRequest req) =>
{
    if (string.IsNullOrWhiteSpace(req.CollectorId) || string.IsNullOrWhiteSpace(req.ReceiptNo))
    {
        return Results.BadRequest(new { success = false, error = "CollectorId and ReceiptNo are required." });
    }

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string colId = req.CollectorId.Trim();
        string colName = colId;
        string? managerId = null;
        string? managerName = null;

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

        // Check if an unconsumed APPROVED request already exists for this collector & receipt
        using (var chkCmd = conn.CreateCommand())
        {
            chkCmd.CommandText = @"
                SELECT TOP 1 Id, ApprovedBy
                FROM ReceiptReprintRequests
                WHERE CollectorId = @cId
                  AND ReceiptNo = @rNo
                  AND Status = 'APPROVED'
                ORDER BY Id DESC";
            chkCmd.Parameters.AddWithValue("@cId", colId);
            chkCmd.Parameters.AddWithValue("@rNo", req.ReceiptNo.Trim());
            using var chkReader = await chkCmd.ExecuteReaderAsync();
            if (await chkReader.ReadAsync())
            {
                return Results.Ok(new
                {
                    success = true,
                    requestId = Convert.ToInt32(chkReader["Id"]),
                    status = "APPROVED",
                    isApproved = true,
                    managerId,
                    managerName = managerName ?? "Supervisor / Management",
                    approvedBy = chkReader["ApprovedBy"] != DBNull.Value ? chkReader["ApprovedBy"].ToString() : (managerName ?? "Supervisor")
                });
            }
        }

        int requestId = 0;
        using (var upCmd = conn.CreateCommand())
        {
            upCmd.CommandText = @"
                IF EXISTS (SELECT 1 FROM ReceiptReprintRequests WHERE CollectorId = @cId AND ReceiptNo = @rNo AND Status = 'PENDING')
                BEGIN
                    UPDATE ReceiptReprintRequests
                    SET CreatedAt = GETDATE(),
                        Reason = @reason,
                        CopyMode = @copyMode,
                        CustomerName = @custName,
                        ReceiptAmount = @amt,
                        ManagerId = @mId,
                        ManagerName = @mName
                    WHERE CollectorId = @cId AND ReceiptNo = @rNo AND Status = 'PENDING';
                    SELECT TOP 1 Id FROM ReceiptReprintRequests WHERE CollectorId = @cId AND ReceiptNo = @rNo AND Status = 'PENDING';
                END
                ELSE
                BEGIN
                    INSERT INTO ReceiptReprintRequests (ReceiptNo, CustomerName, ReceiptAmount, CopyMode, Reason, CollectorId, CollectorName, ManagerId, ManagerName, Status, CreatedAt)
                    VALUES (@rNo, @custName, @amt, @copyMode, @reason, @cId, @cName, @mId, @mName, 'PENDING', GETDATE());
                    SELECT SCOPE_IDENTITY();
                END";
            upCmd.Parameters.AddWithValue("@rNo", req.ReceiptNo.Trim());
            upCmd.Parameters.AddWithValue("@custName", (object?)req.CustomerName?.Trim() ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@amt", req.ReceiptAmount ?? 0m);
            upCmd.Parameters.AddWithValue("@copyMode", string.IsNullOrWhiteSpace(req.CopyMode) ? "all" : req.CopyMode.Trim());
            upCmd.Parameters.AddWithValue("@reason", (object?)req.Reason?.Trim() ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@cId", colId);
            upCmd.Parameters.AddWithValue("@cName", colName);
            upCmd.Parameters.AddWithValue("@mId", (object?)managerId ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@mName", (object?)managerName ?? DBNull.Value);

            var res = await upCmd.ExecuteScalarAsync();
            if (res != null && int.TryParse(res.ToString(), out int id)) requestId = id;
        }

        return Results.Ok(new
        {
            success = true,
            requestId,
            status = "PENDING",
            isApproved = false,
            managerId,
            managerName = managerName ?? "Supervisor / Management",
            message = $"Reprint request sent to {(managerName ?? "Supervisor / Management")}."
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/receipts/reprint-requests Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7j. Check Reprint Request Status
app.MapGet("/api/receipts/reprint-requests/status/{requestId:int}", async (int requestId) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT Id, ReceiptNo, Status, ManagerName, ApprovedBy, ApprovedAt, CreatedAt
            FROM ReceiptReprintRequests
            WHERE Id = @id";
        cmd.Parameters.AddWithValue("@id", requestId);
        using var reader = await cmd.ExecuteReaderAsync();
        if (await reader.ReadAsync())
        {
            string status = reader["Status"]?.ToString() ?? "PENDING";
            return Results.Ok(new
            {
                hasRequest = true,
                requestId = Convert.ToInt32(reader["Id"]),
                receiptNo = reader["ReceiptNo"].ToString(),
                status,
                isApproved = status.Equals("APPROVED", StringComparison.OrdinalIgnoreCase),
                isRejected = status.Equals("REJECTED", StringComparison.OrdinalIgnoreCase),
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : "Supervisor / Management",
                approvedBy = reader["ApprovedBy"] != DBNull.Value ? reader["ApprovedBy"].ToString() : null,
                approvedAt = reader["ApprovedAt"] != DBNull.Value ? Convert.ToDateTime(reader["ApprovedAt"]).ToString("o") : null,
                createdAt = Convert.ToDateTime(reader["CreatedAt"]).ToString("o")
            });
        }
        return Results.NotFound(new { hasRequest = false, status = "NOT_FOUND" });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/receipts/reprint-requests/status Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7k. List Reprint Requests for Assigned Supervisor / Admin
app.MapGet("/api/receipts/reprint-requests", async (string? managerId, bool? onlyPending) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        using var cmd = conn.CreateCommand();
        string sql = @"
            SELECT r.Id, r.ReceiptNo, r.CustomerName, r.ReceiptAmount, r.CopyMode, r.Reason,
                   r.CollectorId, r.CollectorName, r.ManagerId, r.ManagerName,
                   r.Status, r.CreatedAt, r.ApprovedAt, r.ApprovedBy
            FROM ReceiptReprintRequests r
            WHERE 1 = 1";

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
            list.Add(new
            {
                id = Convert.ToInt32(reader["Id"]),
                receiptNo = reader["ReceiptNo"].ToString(),
                customerName = reader["CustomerName"] != DBNull.Value ? reader["CustomerName"].ToString() : "",
                receiptAmount = Convert.ToDecimal(reader["ReceiptAmount"]),
                copyMode = reader["CopyMode"]?.ToString() ?? "all",
                reason = reader["Reason"] != DBNull.Value ? reader["Reason"].ToString() : "",
                collectorId = reader["CollectorId"].ToString(),
                collectorName = reader["CollectorName"]?.ToString() ?? reader["CollectorId"].ToString(),
                managerId = reader["ManagerId"] != DBNull.Value ? reader["ManagerId"].ToString() : null,
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : null,
                status = reader["Status"].ToString(),
                createdAt = Convert.ToDateTime(reader["CreatedAt"]).ToString("o"),
                approvedAt = reader["ApprovedAt"] != DBNull.Value ? Convert.ToDateTime(reader["ApprovedAt"]).ToString("o") : null,
                approvedBy = reader["ApprovedBy"] != DBNull.Value ? reader["ApprovedBy"].ToString() : null
            });
        }

        return Results.Ok(list);
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/receipts/reprint-requests Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7l. Approve Reprint Request
app.MapPost("/api/receipts/reprint-requests/{id:int}/approve", async (int id, ApproveAccessRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        string approverId = req.ApproverId?.Trim() ?? "Supervisor";

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE ReceiptReprintRequests
            SET Status = 'APPROVED',
                ApprovedAt = GETDATE(),
                ApprovedBy = @appBy
            WHERE Id = @id AND Status = 'PENDING'";
        cmd.Parameters.AddWithValue("@id", id);
        cmd.Parameters.AddWithValue("@appBy", approverId);
        int affected = await cmd.ExecuteNonQueryAsync();
        if (affected == 0)
        {
            return Results.NotFound(new { success = false, message = "Pending reprint request not found." });
        }

        return Results.Ok(new { success = true, message = "Reprint request approved." });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/receipts/reprint-requests/{id}/approve Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7m. Reject Reprint Request
app.MapPost("/api/receipts/reprint-requests/{id:int}/reject", async (int id, ApproveAccessRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        string approverId = req.ApproverId?.Trim() ?? "Supervisor";

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE ReceiptReprintRequests
            SET Status = 'REJECTED',
                ApprovedAt = GETDATE(),
                ApprovedBy = @appBy
            WHERE Id = @id AND Status = 'PENDING'";
        cmd.Parameters.AddWithValue("@id", id);
        cmd.Parameters.AddWithValue("@appBy", approverId);
        await cmd.ExecuteNonQueryAsync();

        return Results.Ok(new { success = true, message = "Reprint request rejected." });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/receipts/reprint-requests/{id}/reject Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7n. Consume One-Time Reprint Approval
app.MapPost("/api/receipts/reprint-requests/{id:int}/consume", async (int id) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE ReceiptReprintRequests
            SET Status = 'CONSUMED',
                ConsumedAt = GETDATE()
            WHERE Id = @id AND Status = 'APPROVED'";
        cmd.Parameters.AddWithValue("@id", id);
        await cmd.ExecuteNonQueryAsync();
        return Results.Ok(new { success = true });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/receipts/reprint-requests/{id}/consume Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7o. Request Customer Statement Print Approval from Assigned Supervisor
app.MapPost("/api/customers/statement-requests", async (CreateStatementPrintRequest req) =>
{
    if (string.IsNullOrWhiteSpace(req.CollectorId) || string.IsNullOrWhiteSpace(req.CustomerCode))
    {
        return Results.BadRequest(new { success = false, error = "CollectorId and CustomerCode are required." });
    }

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string colId = req.CollectorId.Trim();
        string colName = colId;
        string? managerId = null;
        string? managerName = null;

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

        // Check if an unconsumed APPROVED request exists for this collector & customer
        using (var chkCmd = conn.CreateCommand())
        {
            chkCmd.CommandText = @"
                SELECT TOP 1 Id, ApprovedBy
                FROM StatementPrintRequests
                WHERE CollectorId = @cId
                  AND CustomerCode = @custCode
                  AND Status = 'APPROVED'
                ORDER BY Id DESC";
            chkCmd.Parameters.AddWithValue("@cId", colId);
            chkCmd.Parameters.AddWithValue("@custCode", req.CustomerCode.Trim());
            using var chkReader = await chkCmd.ExecuteReaderAsync();
            if (await chkReader.ReadAsync())
            {
                return Results.Ok(new
                {
                    success = true,
                    requestId = Convert.ToInt32(chkReader["Id"]),
                    status = "APPROVED",
                    isApproved = true,
                    managerId,
                    managerName = managerName ?? "Supervisor / Management",
                    approvedBy = chkReader["ApprovedBy"] != DBNull.Value ? chkReader["ApprovedBy"].ToString() : (managerName ?? "Supervisor")
                });
            }
        }

        int requestId = 0;
        using (var upCmd = conn.CreateCommand())
        {
            upCmd.CommandText = @"
                IF EXISTS (SELECT 1 FROM StatementPrintRequests WHERE CollectorId = @cId AND CustomerCode = @custCode AND Status = 'PENDING')
                BEGIN
                    UPDATE StatementPrintRequests
                    SET CreatedAt = GETDATE(),
                        Reason = @reason,
                        CustomerName = @custName,
                        ManagerId = @mId,
                        ManagerName = @mName
                    WHERE CollectorId = @cId AND CustomerCode = @custCode AND Status = 'PENDING';
                    SELECT TOP 1 Id FROM StatementPrintRequests WHERE CollectorId = @cId AND CustomerCode = @custCode AND Status = 'PENDING';
                END
                ELSE
                BEGIN
                    INSERT INTO StatementPrintRequests (CustomerCode, CustomerName, Reason, CollectorId, CollectorName, ManagerId, ManagerName, Status, CreatedAt)
                    VALUES (@custCode, @custName, @reason, @cId, @cName, @mId, @mName, 'PENDING', GETDATE());
                    SELECT SCOPE_IDENTITY();
                END";
            upCmd.Parameters.AddWithValue("@custCode", req.CustomerCode.Trim());
            upCmd.Parameters.AddWithValue("@custName", (object?)req.CustomerName?.Trim() ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@reason", (object?)req.Reason?.Trim() ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@cId", colId);
            upCmd.Parameters.AddWithValue("@cName", colName);
            upCmd.Parameters.AddWithValue("@mId", (object?)managerId ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@mName", (object?)managerName ?? DBNull.Value);

            var res = await upCmd.ExecuteScalarAsync();
            if (res != null && int.TryParse(res.ToString(), out int id)) requestId = id;
        }

        return Results.Ok(new
        {
            success = true,
            requestId,
            status = "PENDING",
            isApproved = false,
            managerId,
            managerName = managerName ?? "Supervisor / Management",
            message = $"Statement print request sent to {(managerName ?? "Supervisor / Management")}."
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/customers/statement-requests Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7p. Check Statement Print Request Status
app.MapGet("/api/customers/statement-requests/status/{requestId:int}", async (int requestId) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT Id, CustomerCode, Status, ManagerName, ApprovedBy, ApprovedAt, CreatedAt
            FROM StatementPrintRequests
            WHERE Id = @id";
        cmd.Parameters.AddWithValue("@id", requestId);
        using var reader = await cmd.ExecuteReaderAsync();
        if (await reader.ReadAsync())
        {
            string status = reader["Status"]?.ToString() ?? "PENDING";
            return Results.Ok(new
            {
                hasRequest = true,
                requestId = Convert.ToInt32(reader["Id"]),
                customerCode = reader["CustomerCode"].ToString(),
                status,
                isApproved = status.Equals("APPROVED", StringComparison.OrdinalIgnoreCase),
                isRejected = status.Equals("REJECTED", StringComparison.OrdinalIgnoreCase),
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : "Supervisor / Management",
                approvedBy = reader["ApprovedBy"] != DBNull.Value ? reader["ApprovedBy"].ToString() : null,
                approvedAt = reader["ApprovedAt"] != DBNull.Value ? Convert.ToDateTime(reader["ApprovedAt"]).ToString("o") : null,
                createdAt = Convert.ToDateTime(reader["CreatedAt"]).ToString("o")
            });
        }
        return Results.NotFound(new { hasRequest = false, status = "NOT_FOUND" });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/customers/statement-requests/status Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7q. List Statement Print Requests for Assigned Supervisor / Admin
app.MapGet("/api/customers/statement-requests", async (string? managerId, bool? onlyPending) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        using var cmd = conn.CreateCommand();
        string sql = @"
            SELECT r.Id, r.CustomerCode, r.CustomerName, r.Reason,
                   r.CollectorId, r.CollectorName, r.ManagerId, r.ManagerName,
                   r.Status, r.CreatedAt, r.ApprovedAt, r.ApprovedBy
            FROM StatementPrintRequests r
            WHERE 1 = 1";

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
            list.Add(new
            {
                id = Convert.ToInt32(reader["Id"]),
                customerCode = reader["CustomerCode"].ToString(),
                customerName = reader["CustomerName"] != DBNull.Value ? reader["CustomerName"].ToString() : "",
                reason = reader["Reason"] != DBNull.Value ? reader["Reason"].ToString() : "",
                collectorId = reader["CollectorId"].ToString(),
                collectorName = reader["CollectorName"]?.ToString() ?? reader["CollectorId"].ToString(),
                managerId = reader["ManagerId"] != DBNull.Value ? reader["ManagerId"].ToString() : null,
                managerName = reader["ManagerName"] != DBNull.Value ? reader["ManagerName"].ToString() : null,
                status = reader["Status"].ToString(),
                createdAt = Convert.ToDateTime(reader["CreatedAt"]).ToString("o"),
                approvedAt = reader["ApprovedAt"] != DBNull.Value ? Convert.ToDateTime(reader["ApprovedAt"]).ToString("o") : null,
                approvedBy = reader["ApprovedBy"] != DBNull.Value ? reader["ApprovedBy"].ToString() : null
            });
        }

        return Results.Ok(list);
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[GET /api/customers/statement-requests Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7r. Approve Statement Print Request
app.MapPost("/api/customers/statement-requests/{id:int}/approve", async (int id, ApproveAccessRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        string approverId = req.ApproverId?.Trim() ?? "Supervisor";

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE StatementPrintRequests
            SET Status = 'APPROVED',
                ApprovedAt = GETDATE(),
                ApprovedBy = @appBy
            WHERE Id = @id AND Status = 'PENDING'";
        cmd.Parameters.AddWithValue("@id", id);
        cmd.Parameters.AddWithValue("@appBy", approverId);
        int affected = await cmd.ExecuteNonQueryAsync();
        if (affected == 0)
        {
            return Results.NotFound(new { success = false, message = "Pending statement request not found." });
        }

        return Results.Ok(new { success = true, message = "Statement print request approved." });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/customers/statement-requests/{id}/approve Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7s. Reject Statement Print Request
app.MapPost("/api/customers/statement-requests/{id:int}/reject", async (int id, ApproveAccessRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        string approverId = req.ApproverId?.Trim() ?? "Supervisor";

        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE StatementPrintRequests
            SET Status = 'REJECTED',
                ApprovedAt = GETDATE(),
                ApprovedBy = @appBy
            WHERE Id = @id AND Status = 'PENDING'";
        cmd.Parameters.AddWithValue("@id", id);
        cmd.Parameters.AddWithValue("@appBy", approverId);
        await cmd.ExecuteNonQueryAsync();

        return Results.Ok(new { success = true, message = "Statement print request rejected." });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/customers/statement-requests/{id}/reject Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 7t. Consume One-Time Statement Print Approval
app.MapPost("/api/customers/statement-requests/{id:int}/consume", async (int id) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            UPDATE StatementPrintRequests
            SET Status = 'CONSUMED',
                ConsumedAt = GETDATE()
            WHERE Id = @id AND Status = 'APPROVED'";
        cmd.Parameters.AddWithValue("@id", id);
        await cmd.ExecuteNonQueryAsync();
        return Results.Ok(new { success = true });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/customers/statement-requests/{id}/consume Error]: {ex.Message}");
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

// Shared In-Memory Google Drive Upload Helper (Zero server disk storage)
async Task<(bool success, string fileId, string webViewLink, string? error)> UploadBytesToGoogleDriveAsync(
    SqlConnection conn,
    byte[] fileBytes,
    string finalFileName,
    string mimeType,
    string description)
{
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
            return (false, "", "", "Google Drive is not configured yet. Ask Admin to configure Settings -> Cloud Settings.");

        using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(45) };
        var payload = JsonSerializer.Serialize(new
        {
            action = "upload",
            fileName = finalFileName,
            mimeType,
            folderId,
            fileBase64 = Convert.ToBase64String(fileBytes)
        });
        var res = await http.PostAsync(appsScriptUrl, new StringContent(payload, Encoding.UTF8, "application/json"));
        var body = await res.Content.ReadAsStringAsync();

        if (!res.IsSuccessStatusCode || body.TrimStart().StartsWith("<"))
        {
            return (false, "", "", "Google Drive Apps Script needs authorization (e.g. if Gmail password was recently reset). Existing uploaded files in Drive are safe. Ask Admin to re-authorize the Apps Script once.");
        }

        using var resDoc = JsonDocument.Parse(body);
        bool ok = resDoc.RootElement.TryGetProperty("success", out var sProp) && sProp.GetBoolean();
        if (!ok)
        {
            string errMsg = resDoc.RootElement.TryGetProperty("error", out var eProp) ? (eProp.GetString() ?? "Upload failed") : "Upload failed";
            return (false, "", "", errMsg);
        }
        string dId = resDoc.RootElement.TryGetProperty("fileId", out var fid) ? (fid.GetString() ?? "") : "";
        string dUrl = resDoc.RootElement.TryGetProperty("webViewLink", out var wvl) ? (wvl.GetString() ?? "") : "";
        return (true, dId, dUrl, null);
    }

    var (accessToken, authErr) = await GetGoogleDriveAccessTokenAsync(authMode, clientId, clientSecret, refreshToken, saJson);
    if (string.IsNullOrEmpty(accessToken))
        return (false, "", "", authErr ?? "Google Drive is not connected in Cloud Settings.");

    using var multipart = new MultipartContent("related");
    string metadataJson = string.IsNullOrWhiteSpace(folderId)
        ? JsonSerializer.Serialize(new { name = finalFileName, description })
        : JsonSerializer.Serialize(new { name = finalFileName, parents = new[] { folderId }, description });

    multipart.Add(new StringContent(metadataJson, Encoding.UTF8, "application/json"));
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
        return (false, "", "", $"Google Drive upload failed: {driveBody}");

    using var driveDoc = JsonDocument.Parse(driveBody);
    string driveFileId = driveDoc.RootElement.TryGetProperty("id", out var idProp) ? (idProp.GetString() ?? "") : "";
    string driveViewUrl = driveDoc.RootElement.TryGetProperty("webViewLink", out var urlProp)
        ? (urlProp.GetString() ?? $"https://drive.google.com/file/d/{driveFileId}/view")
        : $"https://drive.google.com/file/d/{driveFileId}/view";

    return (true, driveFileId, driveViewUrl, null);
}

// Direct In-Memory Upload to Google Drive (NEVER writes files to IIS server disk!)
app.MapPost("/api/documents/upload-drive", async (UploadDriveDocumentRequest req) =>
{
    if (string.IsNullOrWhiteSpace(req.FileBase64))
        return Results.BadRequest(new { success = false, error = "Document data is empty." });

    try
    {
        byte[] fileBytes = Convert.FromBase64String(req.FileBase64);
        string mimeType = string.IsNullOrWhiteSpace(req.MimeType) ? "application/pdf" : req.MimeType.Trim();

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

        var (ok, driveFileId, driveViewUrl, err) = await UploadBytesToGoogleDriveAsync(
            conn,
            fileBytes,
            finalFileName,
            mimeType,
            $"JayPharma Receipt: {req.ReceiptNo} | Invoices: {req.InvoiceNumbers} | Customer: {req.CustomerName}");

        if (!ok)
            return Results.BadRequest(new { success = false, error = err });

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

// =========================================================================
// 10. Delivery Management, Truck Sheet Upload, OCR Verification & Reconciliation
// =========================================================================

DateTime ParseDeliveryDateFlexible(string? raw)
{
    if (!string.IsNullOrWhiteSpace(raw))
    {
        string clean = raw.Trim();
        string[] formats = { "dd/MM/yyyy", "d/M/yyyy", "yyyy-MM-dd", "dd-MM-yyyy", "d-M-yyyy", "MM/dd/yyyy", "M/d/yyyy" };
        if (DateTime.TryParseExact(clean, formats, CultureInfo.InvariantCulture, DateTimeStyles.None, out var dt))
            return dt.Date;
        if (DateTime.TryParse(clean, CultureInfo.GetCultureInfo("en-GB"), DateTimeStyles.None, out var dt2))
            return dt2.Date;
    }
    return DateTime.Today;
}

double ParseAmountFlexible(string? raw)
{
    if (string.IsNullOrWhiteSpace(raw)) return 0;
    string clean = Regex.Replace(raw.Trim(), @"[^0-9.\-]", "");
    return double.TryParse(clean, NumberStyles.Any, CultureInfo.InvariantCulture, out var v) ? v : 0;
}

string NormalizeAlphanumeric(string? s) =>
    Regex.Replace((s ?? "").ToUpperInvariant(), @"[^A-Z0-9]", "");

List<ParsedTruckSheetRowDto> ParseCsvRows(byte[] bytes, out string? dateStr, out string? driver, out string? collector, out string? route, out string? vehicle)
{
    dateStr = null; driver = null; collector = null; route = null; vehicle = null;
    var rows = new List<ParsedTruckSheetRowDto>();
    var text = Encoding.UTF8.GetString(bytes);
    var lines = text.Split(new[] { "\r\n", "\n" }, StringSplitOptions.RemoveEmptyEntries);

    List<string> SplitCsvLine(string line)
    {
        var cols = new List<string>();
        var sb = new StringBuilder();
        bool inQuotes = false;
        foreach (char ch in line)
        {
            if (ch == '"') inQuotes = !inQuotes;
            else if (ch == ',' && !inQuotes) { cols.Add(sb.ToString().Trim()); sb.Clear(); }
            else sb.Append(ch);
        }
        cols.Add(sb.ToString().Trim());
        return cols;
    }

    int headerIdx = -1;
    int colInv = -1, colCust = -1, colRem = -1, colTown = -1, colAmt = -1, colRowNo = -1, colCollector = -1;

    for (int i = 0; i < lines.Length; i++)
    {
        var cols = SplitCsvLine(lines[i]);
        for (int c = 0; c < cols.Count - 1; c++)
        {
            string k = cols[c].Trim().ToLowerInvariant();
            string v = cols[c + 1].Trim();
            if (k == "date" && !string.IsNullOrEmpty(v)) dateStr = v;
            else if (k == "driver" && !string.IsNullOrEmpty(v)) driver = v;
            else if ((k == "cash collector" || k == "collector") && !string.IsNullOrEmpty(v)) collector = v;
            else if (k == "route" && !string.IsNullOrEmpty(v)) route = v;
            else if ((k == "vehicle number" || k == "vehicle no" || k == "vehicle") && !string.IsNullOrEmpty(v)) vehicle = v;
        }

        for (int c = 0; c < cols.Count; c++)
        {
            string h = cols[c].Trim().ToLowerInvariant();
            if (h.Contains("invoice number") || h == "invoice no" || h == "inv no" || h == "invoice") colInv = c;
            else if (h.Contains("customer name") || h == "customer") colCust = c;
            else if (h.Contains("remark")) colRem = c;
            else if (h == "town" || h == "city" || h == "area") colTown = c;
            else if (h == "amount" || h == "invoice value" || h == "value") { if (colAmt < 0) colAmt = c; }
            else if (h == "#" || h == "no") colRowNo = c;
            else if (h.Contains("collector")) colCollector = c;
        }
        if (colInv >= 0 && colCust >= 0)
        {
            headerIdx = i;
            break;
        }
    }

    if (headerIdx >= 0)
    {
        int seq = 1;
        for (int i = headerIdx + 1; i < lines.Length; i++)
        {
            var cols = SplitCsvLine(lines[i]);
            if (colInv >= cols.Count) continue;
            string inv = cols[colInv].Trim();
            string cust = colCust < cols.Count ? cols[colCust].Trim() : "";
            if (string.IsNullOrWhiteSpace(inv) || inv.StartsWith("Completed", StringComparison.OrdinalIgnoreCase)) continue;
            if (string.IsNullOrWhiteSpace(cust)) continue;

            int rowNo = colRowNo >= 0 && colRowNo < cols.Count && int.TryParse(cols[colRowNo], out var rn) ? rn : seq;
            rows.Add(new ParsedTruckSheetRowDto(
                rowNo,
                inv,
                null,
                cust,
                colRem >= 0 && colRem < cols.Count ? cols[colRem].Trim() : "",
                colTown >= 0 && colTown < cols.Count ? cols[colTown].Trim() : "",
                colAmt >= 0 && colAmt < cols.Count ? ParseAmountFlexible(cols[colAmt]) : 0,
                colCollector >= 0 && colCollector < cols.Count ? cols[colCollector].Trim() : null
            ));
            seq++;
        }
    }

    return rows;
}

List<ParsedTruckSheetRowDto> ParseExcelRows(byte[] bytes, out string? dateStr, out string? driver, out string? collector, out string? route, out string? vehicle)
{
    dateStr = null; driver = null; collector = null; route = null; vehicle = null;
    var rows = new List<ParsedTruckSheetRowDto>();
    using var ms = new MemoryStream(bytes);
    using var wb = new XLWorkbook(ms);
    var ws = wb.Worksheets.First();
    int maxRow = ws.LastRowUsed()?.RowNumber() ?? 0;
    int maxCol = ws.LastColumnUsed()?.ColumnNumber() ?? 0;

    int headerRow = -1;
    int colInv = -1, colCust = -1, colRem = -1, colTown = -1, colAmt = -1, colRowNo = -1, colCollector = -1;

    for (int r = 1; r <= maxRow; r++)
    {
        for (int c = 1; c < maxCol; c++)
        {
            string k = ws.Cell(r, c).GetFormattedString().Trim().ToLowerInvariant();
            string v = ws.Cell(r, c + 1).GetFormattedString().Trim();
            if (k == "date" && !string.IsNullOrEmpty(v)) dateStr = v;
            else if (k == "driver" && !string.IsNullOrEmpty(v)) driver = v;
            else if ((k == "cash collector" || k == "collector") && !string.IsNullOrEmpty(v)) collector = v;
            else if (k == "route" && !string.IsNullOrEmpty(v)) route = v;
            else if ((k == "vehicle number" || k == "vehicle no" || k == "vehicle") && !string.IsNullOrEmpty(v)) vehicle = v;
        }

        int tmpInv = -1, tmpCust = -1;
        for (int c = 1; c <= maxCol; c++)
        {
            string h = ws.Cell(r, c).GetFormattedString().Trim().ToLowerInvariant();
            if (h.Contains("invoice number") || h == "invoice no" || h == "inv no" || h == "invoice") tmpInv = c;
            else if (h.Contains("customer name") || h == "customer") tmpCust = c;
            else if (h.Contains("remark")) colRem = c;
            else if (h == "town" || h == "city" || h == "area") colTown = c;
            else if (h == "amount" || h == "value") { if (colAmt < 0) colAmt = c; }
            else if (h == "#" || h == "no") colRowNo = c;
            else if (h.Contains("collector")) colCollector = c;
        }
        if (tmpInv > 0 && tmpCust > 0)
        {
            colInv = tmpInv;
            colCust = tmpCust;
            headerRow = r;
            break;
        }
    }

    if (headerRow > 0)
    {
        int seq = 1;
        for (int r = headerRow + 1; r <= maxRow; r++)
        {
            string inv = ws.Cell(r, colInv).GetFormattedString().Trim();
            string cust = ws.Cell(r, colCust).GetFormattedString().Trim();
            if (string.IsNullOrWhiteSpace(inv) || string.IsNullOrWhiteSpace(cust)) continue;
            if (inv.StartsWith("Completed", StringComparison.OrdinalIgnoreCase)) continue;

            int rowNo = colRowNo > 0 && int.TryParse(ws.Cell(r, colRowNo).GetFormattedString().Trim(), out var rn) ? rn : seq;
            rows.Add(new ParsedTruckSheetRowDto(
                rowNo,
                inv,
                null,
                cust,
                colRem > 0 ? ws.Cell(r, colRem).GetFormattedString().Trim() : "",
                colTown > 0 ? ws.Cell(r, colTown).GetFormattedString().Trim() : "",
                colAmt > 0 ? ParseAmountFlexible(ws.Cell(r, colAmt).GetFormattedString()) : 0,
                colCollector > 0 ? ws.Cell(r, colCollector).GetFormattedString().Trim() : null
            ));
            seq++;
        }
    }
    return rows;
}

List<ParsedTruckSheetRowDto> ParsePdfRows(byte[] bytes, out string? dateStr, out string? driver, out string? collector, out string? route, out string? vehicle)
{
    dateStr = null; driver = null; collector = null; route = null; vehicle = null;
    var resultRows = new List<ParsedTruckSheetRowDto>();
    using var doc = PdfDocument.Open(bytes);

    foreach (var page in doc.GetPages())
    {
        var words = page.GetWords().ToList();
        if (words.Count == 0) continue;

        int rotatedCount = words.Count(w => w.TextOrientation == TextOrientation.Rotate90 || w.TextOrientation == TextOrientation.Rotate270);
        bool isVerticalSheet = rotatedCount > words.Count / 2;

        // Helper to normalize coordinate along (rowAxis, colAxis)
        double RowCoord(Word w) => isVerticalSheet ? w.BoundingBox.Left : -w.BoundingBox.Bottom;
        double ColCoord(Word w)
        {
            if (!isVerticalSheet) return w.BoundingBox.Left;
            // In Rotate270, text flows bottom->top? Or top->bottom depending on orientation
            bool r90 = w.TextOrientation == TextOrientation.Rotate90;
            return r90 ? w.BoundingBox.Bottom : -w.BoundingBox.Top;
        }

        // Group words into visual lines using row tolerance
        var sortedByRow = words.OrderBy(RowCoord).ToList();
        var visualLines = new List<List<Word>>();
        foreach (var w in sortedByRow)
        {
            double rc = RowCoord(w);
            var existing = visualLines.FirstOrDefault(line => Math.Abs(RowCoord(line[0]) - rc) < 6.5);
            if (existing != null) existing.Add(w);
            else visualLines.Add(new List<Word> { w });
        }

        // Sort words inside each line along ColCoord; verify direction using "#" vs "Amount" if vertical
        for (int li = 0; li < visualLines.Count; li++)
        {
            visualLines[li] = visualLines[li].OrderBy(ColCoord).ToList();
        }

        // If vertical sheet and header appears reversed (Amount before Invoice), flip ColCoord sign and RowCoord sign check
        int headerLineIdx = -1;
        for (int li = 0; li < visualLines.Count; li++)
        {
            string joined = string.Join(" ", visualLines[li].Select(w => w.Text)).ToLowerInvariant();
            if (joined.Contains("invoice") && (joined.Contains("customer") || joined.Contains("amount")))
            {
                headerLineIdx = li;
                break;
            }
        }

        // Extract top metadata from lines before headerLineIdx (or all lines if header not found yet)
        int metaLimit = headerLineIdx >= 0 ? headerLineIdx : visualLines.Count;
        for (int li = 0; li < metaLimit; li++)
        {
            var lineWords = visualLines[li];
            string lineText = string.Join(" ", lineWords.Select(w => w.Text));

            void ExtractLabelValue(string labelRegex, ref string? target)
            {
                if (!string.IsNullOrEmpty(target)) return;
                var m = Regex.Match(lineText, labelRegex + @"\s*[:\-]?\s*(.+?)(?=\s+(?:No\.?\s*of|Total|Vehicle|Meter|Driver|Cash\s+Collector|Route|Date)\b|$)", RegexOptions.IgnoreCase);
                if (m.Success) target = m.Groups[1].Value.Trim();
            }

            ExtractLabelValue(@"\bDate\b", ref dateStr);
            ExtractLabelValue(@"\bDriver\b", ref driver);
            ExtractLabelValue(@"\bCash\s+Collector\b", ref collector);
            ExtractLabelValue(@"\bRoute\b", ref route);
            ExtractLabelValue(@"\bVehicle\s+Number\b", ref vehicle);
        }

        if (headerLineIdx < 0) continue;

        // Detect column boundaries from headerLine words
        var hdrWords = visualLines[headerLineIdx];
        double? colSharp = null, colInv = null, colCust = null, colRem = null, colTown = null, colAmt = null, colDelStat = null;
        for (int wi = 0; wi < hdrWords.Count; wi++)
        {
            string t = hdrWords[wi].Text.Trim().ToLowerInvariant();
            double c = ColCoord(hdrWords[wi]);
            if (t == "#" && colSharp == null) colSharp = c;
            else if ((t == "invoice" || t == "inv" || t == "inv." || t.StartsWith("invoice")) && colInv == null) colInv = c;
            else if (t == "customer" && colCust == null) colCust = c;
            else if (t.StartsWith("remark") && colRem == null) colRem = c;
            else if (t == "town" && colTown == null) colTown = c;
            else if (t == "amount" && colAmt == null) colAmt = c;
            else if (t == "delivery" && colDelStat == null) colDelStat = c;
        }

        if (colInv == null || colCust == null) continue;

        // Check orientation: if Amount is < colInv, reverse order means row/col axis inverted (handle cleanly via sorted column list)
        var colAnchors = new List<(string name, double pos)>();
        if (colSharp.HasValue) colAnchors.Add(("sharp", colSharp.Value));
        colAnchors.Add(("inv", colInv.Value));
        colAnchors.Add(("cust", colCust.Value));
        if (colRem.HasValue) colAnchors.Add(("rem", colRem.Value));
        if (colTown.HasValue) colAnchors.Add(("town", colTown.Value));
        if (colAmt.HasValue) colAnchors.Add(("amt", colAmt.Value));
        if (colDelStat.HasValue) colAnchors.Add(("delstat", colDelStat.Value));
        colAnchors = colAnchors.OrderBy(a => a.pos).ToList();

        // Check whether rows below header or above header contain the numbered items
        bool rowsAfterHeader = headerLineIdx + 1 < visualLines.Count &&
            visualLines.Skip(headerLineIdx + 1).Take(5).Any(lw => lw.Any(w => int.TryParse(w.Text.Trim(), out _)));
        var candidateLines = rowsAfterHeader
            ? visualLines.Skip(headerLineIdx + 1)
            : visualLines.Take(headerLineIdx).Reverse();

        int seq = 1;
        foreach (var lw in candidateLines)
        {
            string joined = string.Join(" ", lw.Select(w => w.Text));
            if (joined.Contains("Completed By", StringComparison.OrdinalIgnoreCase) ||
                joined.Contains("http", StringComparison.OrdinalIgnoreCase) ||
                joined.Contains("Signature", StringComparison.OrdinalIgnoreCase))
                continue;

            var buckets = new Dictionary<string, List<string>>();
            foreach (var a in colAnchors) buckets[a.name] = new List<string>();

            foreach (var w in lw)
            {
                double wc = ColCoord(w);
                string bestCol = colAnchors[0].name;
                for (int ai = 0; ai < colAnchors.Count; ai++)
                {
                    if (wc >= colAnchors[ai].pos - 10) bestCol = colAnchors[ai].name;
                }
                buckets[bestCol].Add(w.Text);
            }

            string invText = string.Join(" ", buckets["inv"]).Trim();
            string custText = string.Join(" ", buckets["cust"]).Trim();
            if (string.IsNullOrWhiteSpace(invText) || string.IsNullOrWhiteSpace(custText)) continue;
            if (!Regex.IsMatch(invText, @"\d")) continue;

            string sharpText = buckets.ContainsKey("sharp") ? string.Join(" ", buckets["sharp"]).Trim() : "";
            int rowNo = int.TryParse(sharpText, out var rn) ? rn : seq;
            string remText = buckets.ContainsKey("rem") ? string.Join(" ", buckets["rem"]).Trim() : "";
            string townText = buckets.ContainsKey("town") ? string.Join(" ", buckets["town"]).Trim() : "";
            string amtText = buckets.ContainsKey("amt") ? string.Join(" ", buckets["amt"]).Trim() : "";

            resultRows.Add(new ParsedTruckSheetRowDto(
                rowNo,
                invText,
                null,
                custText,
                remText,
                townText,
                ParseAmountFlexible(amtText),
                null
            ));
            seq++;
        }
    }

    return resultRows;
}

// 10a. Parse uploaded Truck Sheet (PDF / XLSX / CSV) in memory and return preview
List<ParsedTruckSheetRowDto> ParseOcrTextRows(string ocrText, out string? dateStr, out string? driver, out string? collector, out string? route, out string? vehicle)
{
    dateStr = null; driver = null; collector = null; route = null; vehicle = null;
    var resultRows = new List<ParsedTruckSheetRowDto>();
    var lines = ocrText.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries)
                       .Select(l => l.Trim())
                       .Where(l => !string.IsNullOrWhiteSpace(l))
                       .ToList();

    int seq = 1;
    foreach (var rawLine in lines)
    {
        string line = Regex.Replace(rawLine.Replace("|", " ").Replace("!", " "), @"\s+", " ").Trim();
        if (string.IsNullOrWhiteSpace(line)) continue;

        if (dateStr == null)
        {
            var dm = Regex.Match(line, @"\bDate\b\s*[:\-]?\s*([0-9]{1,2}[/\-\.][0-9]{1,2}[/\-\.][0-9]{2,4}|[0-9]{4}[/\-\.][0-9]{1,2}[/\-\.][0-9]{1,2})", RegexOptions.IgnoreCase);
            if (dm.Success) dateStr = dm.Groups[1].Value.Trim();
        }
        if (driver == null)
        {
            var m = Regex.Match(line, @"\bDriver\b\s*[:\-]?\s*(.+?)(?=\s*(?:No\.?\s*of|Total|Vehicle|Meter|Cash\s+Collector|Route|Date)\b|$)", RegexOptions.IgnoreCase);
            if (m.Success)
            {
                driver = Regex.Replace(m.Groups[1].Value, @"\s*No\.?\s*of.*$", "", RegexOptions.IgnoreCase)
                              .Trim(' ', ':', '-', '|', '[', ']', '~', '=');
            }
        }
        if (collector == null)
        {
            var m = Regex.Match(line, @"\bCash\s+Collector\b\s*[:\-]?\s*(.+?)(?=\s*(?:No\.?\s*of|Total|Vehicle|Meter|Driver|Route|Date)\b|$)", RegexOptions.IgnoreCase);
            if (m.Success) collector = m.Groups[1].Value.Trim(' ', ':', '-', '|', '[', ']', '~', '=');
        }
        if (route == null)
        {
            var m = Regex.Match(line, @"\bRoute\b\s*[:\-]?\s*(.+?)(?=\s*(?:No\.?\s*of|Total|Vehicle|Meter|Driver|Cash\s+Collector|Date)\b|$)", RegexOptions.IgnoreCase);
            if (m.Success) route = m.Groups[1].Value.Trim(' ', ':', '-', '|', '[', ']', '~', '=');
        }
        if (vehicle == null)
        {
            var m = Regex.Match(line, @"Vehicle\s*(?:Number|No\.?)?\s*[:\-|\s]*([A-Z]{1,3}[-\s]?\d{3,4})", RegexOptions.IgnoreCase);
            if (m.Success)
            {
                vehicle = m.Groups[1].Value.Trim(' ', ':', '-', '|', '[', ']');
            }
            else if (resultRows.Count == 0)
            {
                var plate = Regex.Match(line, @"\b([A-Z][A-Z0-9]{1,2}[-\s]?\d{4})\b");
                if (plate.Success && !plate.Groups[1].Value.StartsWith("INV", StringComparison.OrdinalIgnoreCase))
                {
                    vehicle = plate.Groups[1].Value.Trim();
                }
            }
        }

        if (line.Contains("Invoice", StringComparison.OrdinalIgnoreCase) && line.Contains("Customer", StringComparison.OrdinalIgnoreCase))
            continue;
        if (line.Contains("Total Value", StringComparison.OrdinalIgnoreCase) || line.Contains("Completed By", StringComparison.OrdinalIgnoreCase))
            continue;

        var invMatch = Regex.Match(line, @"\b(INV[-/\s]?\d{3,}|[A-Z]{2,4}[-/]\d{4,}|\d{5,8})\b", RegexOptions.IgnoreCase);
        if (!invMatch.Success) continue;

        string invNo = invMatch.Groups[1].Value.Trim();
        string afterInv = line.Substring(invMatch.Index + invMatch.Length).Trim();
        double amount = 0;
        string? matchedAmtToken = null;

        var amtMatch = Regex.Match(afterInv, @"(\d{1,3}(?:,\d{3})+\.\d{2}|\d+\.\d{2})");
        if (amtMatch.Success)
        {
            matchedAmtToken = amtMatch.Groups[1].Value;
            double.TryParse(matchedAmtToken.Replace(",", ""), System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out amount);
        }
        else
        {
            // OCR sometimes drops the decimal dot in numbers like 1913870 -> 19138.70 or 109560208 -> 1095602.08
            var noDotMatch = Regex.Match(afterInv, @"\b(\d{5,10})\b(?:\s*[^\d]*)$");
            if (noDotMatch.Success && long.TryParse(noDotMatch.Groups[1].Value, out var cents))
            {
                matchedAmtToken = noDotMatch.Groups[1].Value;
                amount = cents / 100.0;
            }
        }

        string rest = afterInv;
        if (matchedAmtToken != null)
        {
            int idxInRest = rest.IndexOf(matchedAmtToken, StringComparison.Ordinal);
            if (idxInRest >= 0)
            {
                rest = (rest.Substring(0, idxInRest) + " " + rest.Substring(idxInRest + matchedAmtToken.Length)).Trim();
            }
        }
        rest = Regex.Replace(rest, @"\s+", " ").Trim(' ', '-', '|', '=', '.', '[', ']', '~');
        if (string.IsNullOrWhiteSpace(rest)) rest = "Customer";

        resultRows.Add(new ParsedTruckSheetRowDto(seq++, invNo, null, rest, "", "", amount, collector));
    }

    return resultRows;
}

app.MapPost("/api/delivery/truck-sheets/parse", async (ParseTruckSheetRequest req) =>
{
    if (string.IsNullOrWhiteSpace(req.FileBase64))
        return Results.BadRequest(new { success = false, error = "File content is empty." });

    try
    {
        byte[] bytes = Convert.FromBase64String(req.FileBase64);
        string ext = Path.GetExtension(req.FileName ?? "").ToLowerInvariant();

        string? dateStr = null, driver = null, collector = null, route = null, vehicle = null;
        List<ParsedTruckSheetRowDto> rows;

        if (!string.IsNullOrWhiteSpace(req.OcrText))
            rows = ParseOcrTextRows(req.OcrText, out dateStr, out driver, out collector, out route, out vehicle);
        else if (ext == ".pdf")
            rows = ParsePdfRows(bytes, out dateStr, out driver, out collector, out route, out vehicle);
        else if (ext == ".xlsx" || ext == ".xlsm")
            rows = ParseExcelRows(bytes, out dateStr, out driver, out collector, out route, out vehicle);
        else
            rows = ParseCsvRows(bytes, out dateStr, out driver, out collector, out route, out vehicle);

        if (rows.Count == 0)
        {
            bool needsOcr = false;
            string diag = "";
            if (ext == ".pdf" && string.IsNullOrWhiteSpace(req.OcrText))
            {
                using var d = PdfDocument.Open(bytes);
                var p1 = d.GetPages().FirstOrDefault();
                var w1 = p1?.GetWords().ToList() ?? new List<Word>();
                if (w1.Count == 0) needsOcr = true;
                diag = $" [PDF pages={d.NumberOfPages}, words={w1.Count}]";
            }
            return Results.BadRequest(new { success = false, needsOcr, error = "Could not detect any invoice rows in this Truck Sheet. Ensure columns 'Invoice Number' and 'Customer Name' are present." + diag });
        }

        DateTime deliveryDate = ParseDeliveryDateFlexible(dateStr);

        // Try matching Cash Collector against Collectors table & CustomerCode against MainERP customers
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string? matchedCollectorId = null;
        string matchedCollectorName = collector ?? "";
        var allCollectors = new List<(string id, string username, string fullName)>();
        using (var cCmd = conn.CreateCommand())
        {
            cCmd.CommandText = "SELECT CollectorId, Username, FullName FROM Collectors WHERE IsActive = 1";
            using var r = await cCmd.ExecuteReaderAsync();
            while (await r.ReadAsync())
            {
                allCollectors.Add((r["CollectorId"].ToString()!, r["Username"].ToString()!, r["FullName"].ToString()!));
            }
        }

        if (!string.IsNullOrWhiteSpace(collector))
        {
            string cleanCol = collector.Trim().ToLowerInvariant();
            var match = allCollectors.FirstOrDefault(c =>
                c.fullName.ToLowerInvariant().Contains(cleanCol) ||
                cleanCol.Contains(c.fullName.ToLowerInvariant()) ||
                c.username.ToLowerInvariant() == cleanCol ||
                c.id.ToLowerInvariant() == cleanCol);
            if (!string.IsNullOrEmpty(match.id))
            {
                matchedCollectorId = match.id;
                matchedCollectorName = match.fullName;
            }
        }

        double totalValue = rows.Sum(x => x.InvoiceAmount);
        int outlets = rows.Select(x => x.CustomerName.Trim().ToLowerInvariant()).Distinct().Count();

        return Results.Ok(new
        {
            success = true,
            deliveryDate = deliveryDate.ToString("yyyy-MM-dd"),
            driverName = driver ?? "",
            collectorId = matchedCollectorId,
            collectorName = matchedCollectorName,
            routeName = route ?? "",
            vehicleNumber = vehicle ?? "",
            totalOutlets = outlets,
            totalOrders = rows.Count,
            totalValue,
            rows = rows.Select(x => new
            {
                rowNo = x.RowNo,
                invoiceNo = x.InvoiceNo,
                customerCode = x.CustomerCode ?? "",
                customerName = x.CustomerName,
                remarks = x.Remarks,
                town = x.Town,
                invoiceAmount = x.InvoiceAmount,
                collectorName = x.CollectorName
            })
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/delivery/truck-sheets/parse Error]: {ex.Message}");
        return Results.BadRequest(new { success = false, error = $"Failed to parse Truck Sheet: {ex.Message}" });
    }
});

// 10b. Confirm & Save Truck Sheet Assignments to Database
app.MapPost("/api/delivery/truck-sheets/confirm", async (ConfirmTruckSheetRequest req) =>
{
    if (req.Rows == null || req.Rows.Count == 0)
        return Results.BadRequest(new { success = false, error = "Truck sheet contains no invoice rows." });

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        DateTime deliveryDate = ParseDeliveryDateFlexible(req.DeliveryDate);
        string sheetCode = $"TS-{deliveryDate:yyyyMMdd}-{DateTime.Now:HHmmss}";
        double totalValue = req.Rows.Sum(r => r.InvoiceAmount);
        int totalOutlets = req.Rows.Select(r => r.CustomerName.Trim().ToLowerInvariant()).Distinct().Count();

        int truckSheetId = 0;
        using (var tsCmd = conn.CreateCommand())
        {
            tsCmd.CommandText = @"
                INSERT INTO DeliveryTruckSheets (SheetCode, DeliveryDate, DriverName, CollectorId, CollectorName, RouteName, VehicleNumber, TotalOutlets, TotalOrders, TotalValue, SourceFileName, UploadedBy)
                VALUES (@code, @date, @driver, @colId, @colName, @route, @veh, @outlets, @orders, @val, @src, @upBy);
                SELECT SCOPE_IDENTITY();";
            tsCmd.Parameters.AddWithValue("@code", sheetCode);
            tsCmd.Parameters.AddWithValue("@date", deliveryDate);
            tsCmd.Parameters.AddWithValue("@driver", (object?)req.DriverName ?? DBNull.Value);
            tsCmd.Parameters.AddWithValue("@colId", (object?)req.CollectorId ?? DBNull.Value);
            tsCmd.Parameters.AddWithValue("@colName", req.CollectorName ?? "");
            tsCmd.Parameters.AddWithValue("@route", (object?)req.RouteName ?? DBNull.Value);
            tsCmd.Parameters.AddWithValue("@veh", (object?)req.VehicleNumber ?? DBNull.Value);
            tsCmd.Parameters.AddWithValue("@outlets", totalOutlets);
            tsCmd.Parameters.AddWithValue("@orders", req.Rows.Count);
            tsCmd.Parameters.AddWithValue("@val", totalValue);
            tsCmd.Parameters.AddWithValue("@src", (object?)req.SourceFileName ?? DBNull.Value);
            tsCmd.Parameters.AddWithValue("@upBy", (object?)req.UploadedBy ?? DBNull.Value);
            var res = await tsCmd.ExecuteScalarAsync();
            truckSheetId = Convert.ToInt32(res);
        }

        foreach (var row in req.Rows)
        {
            using var aCmd = conn.CreateCommand();
            aCmd.CommandText = @"
                INSERT INTO DeliveryAssignments
                    (TruckSheetId, RowNo, InvoiceNo, CustomerCode, CustomerName, Remarks, Town, InvoiceAmount, CollectorId, CollectorName, DeliveryDate, DeliveryStatus, VerificationStatus)
                VALUES
                    (@tsId, @rowNo, @invNo, @custCode, @custName, @rem, @town, @amt, @colId, @colName, @date, 'AWAITING_ACTION', 'PENDING')";
            aCmd.Parameters.AddWithValue("@tsId", truckSheetId);
            aCmd.Parameters.AddWithValue("@rowNo", row.RowNo);
            aCmd.Parameters.AddWithValue("@invNo", row.InvoiceNo.Trim());
            aCmd.Parameters.AddWithValue("@custCode", (object?)row.CustomerCode ?? DBNull.Value);
            aCmd.Parameters.AddWithValue("@custName", row.CustomerName.Trim());
            aCmd.Parameters.AddWithValue("@rem", (object?)row.Remarks ?? DBNull.Value);
            aCmd.Parameters.AddWithValue("@town", (object?)row.Town ?? DBNull.Value);
            aCmd.Parameters.AddWithValue("@amt", row.InvoiceAmount);
            aCmd.Parameters.AddWithValue("@colId", (object?)req.CollectorId ?? DBNull.Value);
            aCmd.Parameters.AddWithValue("@colName", string.IsNullOrWhiteSpace(row.CollectorName) ? (req.CollectorName ?? "") : row.CollectorName);
            aCmd.Parameters.AddWithValue("@date", deliveryDate);
            await aCmd.ExecuteNonQueryAsync();
        }

        return Results.Ok(new
        {
            success = true,
            truckSheetId,
            sheetCode,
            assignedCount = req.Rows.Count,
            message = $"Truck Sheet '{sheetCode}' uploaded and {req.Rows.Count} invoices assigned to {req.CollectorName}!"
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/delivery/truck-sheets/confirm Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 10c. Collector's Assigned Deliveries List
app.MapGet("/api/delivery/collector/{collectorId}", async (string collectorId, string? fullName) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = @"
            SELECT a.Id, a.TruckSheetId, ts.SheetCode, ts.DriverName, ts.RouteName, ts.VehicleNumber,
                   a.RowNo, a.InvoiceNo, a.CustomerCode, a.CustomerName, a.Remarks, a.Town, a.InvoiceAmount,
                   a.CollectorId, a.CollectorName, a.DeliveryDate, a.DeliveryStatus, a.VerificationStatus,
                   a.StatusNotes, a.ExceptionReason, a.UpdatedAt, a.UploadedAt
            FROM DeliveryAssignments a
            LEFT JOIN DeliveryTruckSheets ts ON a.TruckSheetId = ts.Id
            WHERE a.DeliveryStatus <> 'REMOVED_BY_ADMIN'
              AND (LOWER(LTRIM(RTRIM(ISNULL(a.CollectorId, '')))) = LOWER(LTRIM(RTRIM(@cId)))
                   OR (@fName <> '' AND LOWER(LTRIM(RTRIM(a.CollectorName))) LIKE '%' + LOWER(LTRIM(RTRIM(@fName))) + '%'))
            ORDER BY a.DeliveryDate DESC, a.TruckSheetId DESC, a.RowNo ASC";
        cmd.Parameters.AddWithValue("@cId", collectorId.Trim());
        cmd.Parameters.AddWithValue("@fName", (fullName ?? "").Trim());

        using var reader = await cmd.ExecuteReaderAsync();
        var list = new List<object>();
        while (await reader.ReadAsync())
        {
            // Strict Section 6 access control: Do NOT expose DriveFileId/DriveViewUrl to Cash Collectors!
            list.Add(new
            {
                id = Convert.ToInt32(reader["Id"]),
                truckSheetId = Convert.ToInt32(reader["TruckSheetId"]),
                sheetCode = reader["SheetCode"]?.ToString() ?? "",
                driverName = reader["DriverName"]?.ToString() ?? "",
                routeName = reader["RouteName"]?.ToString() ?? "",
                vehicleNumber = reader["VehicleNumber"]?.ToString() ?? "",
                rowNo = Convert.ToInt32(reader["RowNo"]),
                invoiceNo = reader["InvoiceNo"].ToString()!,
                customerCode = reader["CustomerCode"]?.ToString() ?? "",
                customerName = reader["CustomerName"].ToString()!,
                remarks = reader["Remarks"]?.ToString() ?? "",
                town = reader["Town"]?.ToString() ?? "",
                invoiceAmount = Convert.ToDouble(reader["InvoiceAmount"]),
                collectorId = reader["CollectorId"]?.ToString() ?? "",
                collectorName = reader["CollectorName"].ToString()!,
                deliveryDate = Convert.ToDateTime(reader["DeliveryDate"]).ToString("yyyy-MM-dd"),
                deliveryStatus = reader["DeliveryStatus"].ToString()!,
                verificationStatus = reader["VerificationStatus"].ToString()!,
                statusNotes = reader["StatusNotes"]?.ToString() ?? "",
                exceptionReason = reader["ExceptionReason"]?.ToString() ?? "",
                updatedAt = Convert.ToDateTime(reader["UpdatedAt"]).ToString("o"),
                uploadedAt = reader["UploadedAt"] != DBNull.Value ? Convert.ToDateTime(reader["UploadedAt"]).ToString("o") : null
            });
        }
        return Results.Ok(list);
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

// 10d. Upload Signed Invoice PDF Scan (OCR Verified + Duplicate Prevention + <InvoiceNo>.pdf Naming + Direct Drive Upload)
app.MapPost("/api/delivery/assignments/{id:int}/upload-scan", async (int id, DeliveryScanUploadRequest req) =>
{
    if (string.IsNullOrWhiteSpace(req.FileBase64))
        return Results.BadRequest(new { success = false, error = "Scanned PDF data is empty." });

    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        string invoiceNo = "", customerName = "", customerCode = "", collectorId = "", collectorName = "", currentStatus = "", existingDriveId = "";
        DateTime deliveryDate = DateTime.Today;

        using (var fetchCmd = conn.CreateCommand())
        {
            fetchCmd.CommandText = "SELECT InvoiceNo, CustomerName, CustomerCode, CollectorId, CollectorName, DeliveryDate, DeliveryStatus, DriveFileId FROM DeliveryAssignments WHERE Id = @id";
            fetchCmd.Parameters.AddWithValue("@id", id);
            using var r = await fetchCmd.ExecuteReaderAsync();
            if (!await r.ReadAsync())
                return Results.NotFound(new { success = false, error = "Delivery assignment not found." });

            invoiceNo = r["InvoiceNo"].ToString()!;
            customerName = r["CustomerName"].ToString()!;
            customerCode = r["CustomerCode"]?.ToString() ?? "";
            collectorId = r["CollectorId"]?.ToString() ?? req.CollectorId ?? "";
            collectorName = r["CollectorName"].ToString()!;
            deliveryDate = Convert.ToDateTime(r["DeliveryDate"]);
            currentStatus = r["DeliveryStatus"].ToString()!;
            existingDriveId = r["DriveFileId"]?.ToString() ?? "";
        }

        // Duplicate Upload Prevention (Section 5)
        if (currentStatus.Equals("SCANNED_UPLOADED", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(existingDriveId))
        {
            return Results.Conflict(new
            {
                success = false,
                error = $"Duplicate upload blocked: Signed document for Invoice '{invoiceNo}' has already been uploaded. Collectors cannot replace or delete uploaded documents."
            });
        }

        bool isManualRequest = string.Equals(req.VerificationMode, "MANUAL_REQUEST", StringComparison.OrdinalIgnoreCase);
        if (!isManualRequest)
        {
            // Enforce OCR invoice number verification
            string normTarget = NormalizeAlphanumeric(invoiceNo);
            string normOcr = NormalizeAlphanumeric(req.OcrDetectedInvoiceNo);
            string normFullText = NormalizeAlphanumeric(req.OcrFullText);
            if (string.IsNullOrEmpty(normTarget) ||
                (!normOcr.Contains(normTarget) && !normFullText.Contains(normTarget)))
            {
                return Results.BadRequest(new
                {
                    success = false,
                    error = $"OCR verification failed: Scanned document does not match Invoice '{invoiceNo}'. Detected: '{req.OcrDetectedInvoiceNo ?? "Unreadable"}'."
                });
            }
        }

        byte[] pdfBytes = Convert.FromBase64String(req.FileBase64);
        string safeInvName = Regex.Replace(invoiceNo.Trim(), @"[^a-zA-Z0-9._-]+", "-").Trim('-');
        string driveFileName = $"{safeInvName}.pdf";
        string description = $"JayPharma Signed Invoice | Invoice: {invoiceNo} | Customer: {customerName} ({customerCode}) | Date: {deliveryDate:yyyy-MM-dd} | Collector: {collectorName} ({collectorId})";

        var (ok, driveFileId, driveViewUrl, driveErr) = await UploadBytesToGoogleDriveAsync(conn, pdfBytes, driveFileName, "application/pdf", description);
        if (!ok)
        {
            // Record scan/upload error in DB for reconciliation visibility
            using var errCmd = conn.CreateCommand();
            errCmd.CommandText = "UPDATE DeliveryAssignments SET DeliveryStatus = 'SCAN_UPLOAD_ERROR', StatusNotes = @err, UpdatedAt = GETDATE() WHERE Id = @id";
            errCmd.Parameters.AddWithValue("@id", id);
            errCmd.Parameters.AddWithValue("@err", driveErr ?? "Drive upload failed");
            await errCmd.ExecuteNonQueryAsync();

            return Results.BadRequest(new { success = false, error = driveErr });
        }

        string nextStatus = isManualRequest ? "DELIVERED_NO_PROOF" : "SCANNED_UPLOADED";
        string nextVerif = isManualRequest ? "MANUAL_VERIFICATION_REQUESTED" : "OCR_MATCHED";

        using (var upCmd = conn.CreateCommand())
        {
            upCmd.CommandText = @"
                UPDATE DeliveryAssignments
                SET DeliveryStatus = @status,
                    VerificationStatus = @verif,
                    OcrDetectedInvoiceNo = @ocrInv,
                    DriveFileId = @dId,
                    DriveFileName = @dName,
                    DriveViewUrl = @dUrl,
                    StatusNotes = @notes,
                    UpdatedAt = GETDATE(),
                    UploadedAt = GETDATE()
                WHERE Id = @id";
            upCmd.Parameters.AddWithValue("@id", id);
            upCmd.Parameters.AddWithValue("@status", nextStatus);
            upCmd.Parameters.AddWithValue("@verif", nextVerif);
            upCmd.Parameters.AddWithValue("@ocrInv", (object?)req.OcrDetectedInvoiceNo ?? DBNull.Value);
            upCmd.Parameters.AddWithValue("@dId", driveFileId);
            upCmd.Parameters.AddWithValue("@dName", driveFileName);
            upCmd.Parameters.AddWithValue("@dUrl", driveViewUrl);
            upCmd.Parameters.AddWithValue("@notes", isManualRequest ? "Pending Head Office manual verification of scanned PDF." : "Verified via OCR & uploaded to Google Drive.");
            await upCmd.ExecuteNonQueryAsync();
        }

        return Results.Ok(new
        {
            success = true,
            fileName = driveFileName,
            deliveryStatus = nextStatus,
            verificationStatus = nextVerif,
            message = isManualRequest
                ? $"Scan '{driveFileName}' submitted for Head Office Manual Verification."
                : $"Invoice '{invoiceNo}' verified and uploaded as '{driveFileName}'!"
        });
    }
    catch (Exception ex)
    {
        Console.WriteLine($"[POST /api/delivery/assignments/{id}/upload-scan Error]: {ex.Message}");
        return Results.Problem(ex.Message);
    }
});

// 10e. Collector Status Update (Not Delivered / Delivered without proof)
app.MapPost("/api/delivery/assignments/{id:int}/status", async (int id, UpdateDeliveryStatusRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        using var checkCmd = conn.CreateCommand();
        checkCmd.CommandText = "SELECT DeliveryStatus FROM DeliveryAssignments WHERE Id = @id";
        checkCmd.Parameters.AddWithValue("@id", id);
        var cur = (await checkCmd.ExecuteScalarAsync())?.ToString();
        if (cur == null) return Results.NotFound(new { error = "Assignment not found." });
        if (cur == "SCANNED_UPLOADED")
            return Results.Conflict(new { error = "Cannot modify an invoice whose signed scan has already been uploaded." });

        using var upCmd = conn.CreateCommand();
        upCmd.CommandText = @"
            UPDATE DeliveryAssignments
            SET DeliveryStatus = @status,
                StatusNotes = @notes,
                UpdatedAt = GETDATE()
            WHERE Id = @id";
        upCmd.Parameters.AddWithValue("@id", id);
        upCmd.Parameters.AddWithValue("@status", req.DeliveryStatus.Trim());
        upCmd.Parameters.AddWithValue("@notes", (object?)req.Notes ?? DBNull.Value);
        await upCmd.ExecuteNonQueryAsync();
        return Results.Ok(new { success = true });
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

// 10f. Head Office Reconciliation & Searchable Historical Archive
app.MapGet("/api/delivery/reconciliation", async (string? search, string? date, string? collectorId, string? status) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();

        using var cmd = conn.CreateCommand();
        var sb = new StringBuilder(@"
            SELECT a.Id, a.TruckSheetId, ts.SheetCode, ts.DriverName, ts.RouteName, ts.VehicleNumber,
                   a.RowNo, a.InvoiceNo, a.CustomerCode, a.CustomerName, a.Remarks, a.Town, a.InvoiceAmount,
                   a.CollectorId, a.CollectorName, a.DeliveryDate, a.DeliveryStatus, a.VerificationStatus,
                   a.OcrDetectedInvoiceNo, a.DriveFileId, a.DriveFileName, a.DriveViewUrl,
                   a.StatusNotes, a.ExceptionReason, a.AuthorizedBy, a.UpdatedAt, a.UploadedAt
            FROM DeliveryAssignments a
            LEFT JOIN DeliveryTruckSheets ts ON a.TruckSheetId = ts.Id
            WHERE 1=1");

        if (!string.IsNullOrWhiteSpace(search))
        {
            sb.Append(@" AND (
                a.InvoiceNo LIKE '%' + @search + '%' OR
                a.CustomerName LIKE '%' + @search + '%' OR
                ISNULL(a.CustomerCode, '') LIKE '%' + @search + '%' OR
                a.CollectorName LIKE '%' + @search + '%'
            )");
            cmd.Parameters.AddWithValue("@search", search.Trim());
        }
        if (!string.IsNullOrWhiteSpace(date) && DateTime.TryParse(date, out var parsedDt))
        {
            sb.Append(" AND a.DeliveryDate = @date");
            cmd.Parameters.AddWithValue("@date", parsedDt.Date);
        }
        if (!string.IsNullOrWhiteSpace(collectorId) && !collectorId.Equals("ALL", StringComparison.OrdinalIgnoreCase))
        {
            sb.Append(" AND (LOWER(LTRIM(RTRIM(ISNULL(a.CollectorId,'')))) = LOWER(@cId) OR LOWER(a.CollectorName) LIKE '%' + LOWER(@cId) + '%')");
            cmd.Parameters.AddWithValue("@cId", collectorId.Trim());
        }
        if (!string.IsNullOrWhiteSpace(status) && !status.Equals("ALL", StringComparison.OrdinalIgnoreCase))
        {
            sb.Append(" AND a.DeliveryStatus = @status");
            cmd.Parameters.AddWithValue("@status", status.Trim());
        }

        sb.Append(" ORDER BY a.DeliveryDate DESC, a.TruckSheetId DESC, a.RowNo ASC");
        cmd.CommandText = sb.ToString();

        var items = new List<Dictionary<string, object?>>();
        using (var reader = await cmd.ExecuteReaderAsync())
        {
            while (await reader.ReadAsync())
            {
                items.Add(new Dictionary<string, object?>
                {
                    ["id"] = Convert.ToInt32(reader["Id"]),
                    ["truckSheetId"] = Convert.ToInt32(reader["TruckSheetId"]),
                    ["sheetCode"] = reader["SheetCode"]?.ToString() ?? "",
                    ["driverName"] = reader["DriverName"]?.ToString() ?? "",
                    ["routeName"] = reader["RouteName"]?.ToString() ?? "",
                    ["vehicleNumber"] = reader["VehicleNumber"]?.ToString() ?? "",
                    ["rowNo"] = Convert.ToInt32(reader["RowNo"]),
                    ["invoiceNo"] = reader["InvoiceNo"].ToString(),
                    ["customerCode"] = reader["CustomerCode"]?.ToString() ?? "",
                    ["customerName"] = reader["CustomerName"].ToString(),
                    ["remarks"] = reader["Remarks"]?.ToString() ?? "",
                    ["town"] = reader["Town"]?.ToString() ?? "",
                    ["invoiceAmount"] = Convert.ToDouble(reader["InvoiceAmount"]),
                    ["collectorId"] = reader["CollectorId"]?.ToString() ?? "",
                    ["collectorName"] = reader["CollectorName"].ToString(),
                    ["deliveryDate"] = Convert.ToDateTime(reader["DeliveryDate"]).ToString("yyyy-MM-dd"),
                    ["deliveryStatus"] = reader["DeliveryStatus"].ToString(),
                    ["verificationStatus"] = reader["VerificationStatus"].ToString(),
                    ["ocrDetectedInvoiceNo"] = reader["OcrDetectedInvoiceNo"]?.ToString(),
                    ["driveFileId"] = reader["DriveFileId"]?.ToString(),
                    ["driveFileName"] = reader["DriveFileName"]?.ToString(),
                    ["driveViewUrl"] = reader["DriveViewUrl"]?.ToString(),
                    ["statusNotes"] = reader["StatusNotes"]?.ToString(),
                    ["exceptionReason"] = reader["ExceptionReason"]?.ToString(),
                    ["authorizedBy"] = reader["AuthorizedBy"]?.ToString(),
                    ["updatedAt"] = Convert.ToDateTime(reader["UpdatedAt"]).ToString("o"),
                    ["uploadedAt"] = reader["UploadedAt"] != DBNull.Value ? Convert.ToDateTime(reader["UploadedAt"]).ToString("o") : null
                });
            }
        }

        int total = items.Count;
        int scanned = items.Count(i => (string?)i["deliveryStatus"] == "SCANNED_UPLOADED");
        int deliveredNoProof = items.Count(i => (string?)i["deliveryStatus"] == "DELIVERED_NO_PROOF");
        int notDelivered = items.Count(i => (string?)i["deliveryStatus"] == "NOT_DELIVERED");
        int errors = items.Count(i => (string?)i["deliveryStatus"] == "SCAN_UPLOAD_ERROR");
        int awaiting = items.Count(i => (string?)i["deliveryStatus"] == "AWAITING_ACTION");
        int exceptions = items.Count(i => (string?)i["deliveryStatus"] == "AUTHORISED_EXCEPTION");
        int removed = items.Count(i => (string?)i["deliveryStatus"] == "REMOVED_BY_ADMIN");
        int manualPending = items.Count(i => (string?)i["verificationStatus"] == "MANUAL_VERIFICATION_REQUESTED");

        return Results.Ok(new
        {
            summary = new { total, scanned, deliveredNoProof, notDelivered, errors, awaiting, exceptions, removed, manualPending },
            items
        });
    }
    catch (Exception ex)
    {
        return Results.Problem(ex.Message);
    }
});

// 10g. Head Office Authorization: Approve Manual Verification / Reject Rescan / Record Exception / Admin Remove & Restore
app.MapPost("/api/delivery/assignments/{id:int}/authorize", async (int id, AuthorizeDeliveryRequest req) =>
{
    try
    {
        using var conn = new SqlConnection(connectionString);
        await conn.OpenAsync();
        string action = (req.Action ?? "").Trim().ToUpperInvariant();

        if (action == "REMOVE_DOCUMENT" || action == "RESTORE_PENDING")
        {
            string actorId = (req.ActorCollectorId ?? "").Trim();
            if (string.IsNullOrEmpty(actorId))
                return Results.Json(new { success = false, error = "Only Admin accounts can remove or restore delivery documents." }, statusCode: 403);

            using var adminCheckCmd = conn.CreateCommand();
            adminCheckCmd.CommandText = @"
                SELECT COUNT(*)
                FROM Collectors
                WHERE LOWER(LTRIM(RTRIM(CollectorId))) = LOWER(@actorId)
                  AND LOWER(LTRIM(RTRIM(ISNULL(AccessLevel, '')))) = 'admin'
                  AND IsActive = 1";
            adminCheckCmd.Parameters.AddWithValue("@actorId", actorId);
            var adminCount = Convert.ToInt32(await adminCheckCmd.ExecuteScalarAsync());
            if (adminCount <= 0)
                return Results.Json(new { success = false, error = "Only Admin accounts can remove or restore delivery documents." }, statusCode: 403);

            using var statusCmd = conn.CreateCommand();
            statusCmd.CommandText = "SELECT DeliveryStatus FROM DeliveryAssignments WHERE Id = @id";
            statusCmd.Parameters.AddWithValue("@id", id);
            var curStatus = (await statusCmd.ExecuteScalarAsync())?.ToString();
            if (curStatus == null)
                return Results.NotFound(new { success = false, error = "Assignment not found." });
            if (curStatus.Equals("SCANNED_UPLOADED", StringComparison.OrdinalIgnoreCase))
                return Results.Conflict(new { success = false, error = "Cannot remove or restore an invoice whose signed scan has already been uploaded." });

            if (action == "REMOVE_DOCUMENT" && string.IsNullOrWhiteSpace(req.Notes))
                return Results.BadRequest(new { success = false, error = "A reason is required to remove a document." });
        }

        using var cmd = conn.CreateCommand();

        if (action == "APPROVE_MANUAL")
        {
            cmd.CommandText = @"
                UPDATE DeliveryAssignments
                SET DeliveryStatus = 'SCANNED_UPLOADED',
                    VerificationStatus = 'MANUALLY_AUTHORIZED',
                    AuthorizedBy = @authBy,
                    StatusNotes = @notes,
                    UpdatedAt = GETDATE()
                WHERE Id = @id";
        }
        else if (action == "REJECT_RESCAN")
        {
            cmd.CommandText = @"
                UPDATE DeliveryAssignments
                SET DeliveryStatus = 'SCAN_UPLOAD_ERROR',
                    VerificationStatus = 'MISMATCH_BLOCKED',
                    DriveFileId = NULL,
                    DriveFileName = NULL,
                    DriveViewUrl = NULL,
                    AuthorizedBy = @authBy,
                    StatusNotes = @notes,
                    UpdatedAt = GETDATE()
                WHERE Id = @id";
        }
        else if (action == "REMOVE_DOCUMENT")
        {
            cmd.CommandText = @"
                UPDATE DeliveryAssignments
                SET DeliveryStatus = 'REMOVED_BY_ADMIN',
                    ExceptionReason = @notes,
                    StatusNotes = @notes,
                    AuthorizedBy = @authBy,
                    UpdatedAt = GETDATE()
                WHERE Id = @id";
        }
        else if (action == "RESTORE_PENDING")
        {
            cmd.CommandText = @"
                UPDATE DeliveryAssignments
                SET DeliveryStatus = 'AWAITING_ACTION',
                    VerificationStatus = 'PENDING',
                    ExceptionReason = NULL,
                    StatusNotes = CASE WHEN LEN(LTRIM(RTRIM(ISNULL(@notes, '')))) > 0 THEN @notes ELSE 'Restored to Pending by Admin' END,
                    AuthorizedBy = @authBy,
                    UpdatedAt = GETDATE()
                WHERE Id = @id";
        }
        else // RECORD_EXCEPTION
        {
            cmd.CommandText = @"
                UPDATE DeliveryAssignments
                SET DeliveryStatus = 'AUTHORISED_EXCEPTION',
                    ExceptionReason = @notes,
                    AuthorizedBy = @authBy,
                    UpdatedAt = GETDATE()
                WHERE Id = @id";
        }

        cmd.Parameters.AddWithValue("@id", id);
        cmd.Parameters.AddWithValue("@authBy", req.AuthorizedBy ?? "Head Office");
        cmd.Parameters.AddWithValue("@notes", req.Notes ?? "");
        await cmd.ExecuteNonQueryAsync();
        return Results.Ok(new { success = true });
    }
    catch (Exception ex)
    {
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

record CreateReceiptBatchDto(List<CreateReceiptDto> Receipts);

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

record UpdatePasswordRequest(
    string Password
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

record CreateReprintRequest(
    string CollectorId,
    string ReceiptNo,
    string? CustomerName = null,
    decimal? ReceiptAmount = null,
    string? CopyMode = "all",
    string? Reason = null
);

record CreateStatementPrintRequest(
    string CollectorId,
    string CustomerCode,
    string? CustomerName = null,
    string? Reason = null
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

record ParsedTruckSheetRowDto(
    int RowNo,
    string InvoiceNo,
    string? CustomerCode,
    string CustomerName,
    string Remarks,
    string Town,
    double InvoiceAmount,
    string? CollectorName
);

record ParseTruckSheetRequest(
    string? FileName,
    string FileBase64,
    string? OcrText = null
);

record ConfirmTruckSheetRequest(
    string DeliveryDate,
    string? DriverName,
    string? CollectorId,
    string CollectorName,
    string? RouteName,
    string? VehicleNumber,
    string? SourceFileName,
    string? UploadedBy,
    List<ParsedTruckSheetRowDto> Rows
);

record DeliveryScanUploadRequest(
    string FileBase64,
    string? OcrDetectedInvoiceNo,
    string? OcrFullText,
    string? VerificationMode,
    string? CollectorId
);

record UpdateDeliveryStatusRequest(
    string DeliveryStatus,
    string? Notes
);

record AuthorizeDeliveryRequest(
    string Action,
    string? AuthorizedBy,
    string? Notes,
    string? ActorCollectorId = null
);
