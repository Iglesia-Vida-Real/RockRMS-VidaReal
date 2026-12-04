/*
    19.9.0_revision_detalle.sql — detalle de los errores NUEVOS o que SUBEN desde la 19.8.1 (complemento de A2).

    Por qué existe: 19.9.0_revision_prod.sql (A2, 2026-12-04) marcó errores nuevos desde la ventana del 27-nov (Lava,
    validación de correo, un atributo 'ExcelTableHtml' de un workflow, bloqueos el domingo, etc.) sin decir de qué
    página, bloque o workflow vienen. Este archivo lo dice, para decidir si alguno afecta a la gente.

    SOLO LECTURA. Solo SELECT y PRINT, más SET NOCOUNT, READ UNCOMMITTED y DEADLOCK_PRIORITY LOW (no bloquea al sitio).
    Datos personales: no muestra nombres, correos, teléfonos ni direcciones completas. Textos cortados, dígitos como #,
    todo lo que sigue a una «@» se corta y las direcciones de página van sin lo que sigue a «?». Las líneas de la pila son
    nombres de código. Aun así, la salida se queda fuera del repo (es público).

    Uso (servidor web de prod; la salida queda en el Escritorio):
        powershell -NoProfile -ExecutionPolicy Bypass -File .\Invoke-SqlDesdeWeb.ps1 -Archivo .\19.9.0_revision_detalle.sql
    En local:
        sqlcmd -S . -d Rock19Test -E -I -f 65001 -W -s "|" -i 19.9.0_revision_detalle.sql
    Requiere SQL Server 2022 / compatibilidad 160 (STRING_SPLIT con ordinal); prod: 2022 / 160.
*/
SET NOCOUNT ON;
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;
SET DEADLOCK_PRIORITY LOW;

DECLARE @Ventana datetime = CONVERT( datetime, '2026-11-27 21:52:00', 120 );  -- inicio de la ventana de la 19.8.1
DECLARE @Desde   datetime = CONVERT( datetime, '2026-11-13 00:00:00', 120 );  -- mismo «antes» que A2

PRINT N'== D1. Errores nuevos o que suben desde la ventana: de dónde vienen (agrupados)';
PRINT N'-- Categoria | Antes | Despues | Primera | Ultima | IdEjemplo | Tipo | Source | Pagina | Ruta | Pila (líneas de código propias de Rock/plugins) | Texto';

WITH e AS (
    SELECT el.Id, el.CreatedDateTime, el.ExceptionType, el.Source, el.PageId, el.Description, el.StackTrace, el.PageUrl,
        CASE
            WHEN el.Description LIKE N'%ExcelTableHtml%'                           THEN N'01 Atributo ExcelTableHtml (workflow)'
            WHEN el.Description LIKE N'%Property=Email%'                           THEN N'02 Correo inválido al guardar persona'
            WHEN el.Description LIKE N'Lava Error: An identifier was expected%'    THEN N'03 Lava mal escrita'
            WHEN el.Description LIKE N'%Invalid column name ''ScheduleId''%'
              OR el.Description LIKE N'SqlBlock Render failed%'
              OR el.Description LIKE N'%{[%] sql [%]}%'                          THEN N'04 Lava {% sql %}'
            WHEN el.Description LIKE N'%ObjectContext instance has been disposed%'
              OR el.Description LIKE N'Lava Template Render failed%'              THEN N'05 Lava al mostrar (contexto cerrado)'
            WHEN el.Description LIKE N'%deadlocked%'
              OR el.Description LIKE N'Store update, insert, or delete%'          THEN N'06 Bloqueo o concurrencia en la BD'
            WHEN el.Description LIKE N'Nullable object must have a value%'         THEN N'07 Nullable sin valor'
            WHEN el.Description LIKE N'Apple PassKit log%'                         THEN N'08 Apple Wallet (PassKit)'
            WHEN el.Description LIKE N'reCAPTCHA%'                                 THEN N'09 reCAPTCHA'
            WHEN el.Description LIKE N'The object cannot be deleted because it was not found%' THEN N'10 Borrar objeto que no está'
            WHEN el.Description LIKE N'Exception of type ''System.Web.HttpException'' was thrown.%' THEN N'11 HttpException sin texto (trace.axd)'
            WHEN el.PageId IN ( 826, 837, 928 ) AND el.ExceptionType LIKE N'%NullReference%' THEN N'12 NullReference en Reservas / Pase digital / Enroll'
            WHEN el.Description LIKE N'%Request.Path value was detected%'          THEN N'13 Ruta peligrosa (bots)'
        END AS Categoria
    FROM ExceptionLog el
    WHERE el.CreatedDateTime >= @Desde
),
f AS (
    SELECT e.*,
        Pila = ISNULL( (
            SELECT STRING_AGG( LTRIM( LEFT( s.value, CHARINDEX( N'(', s.value + N'(' ) - 1 ) ), N' > ' ) WITHIN GROUP ( ORDER BY s.ordinal )
            FROM ( SELECT TOP 3 value, ordinal
                   FROM STRING_SPLIT( REPLACE( ISNULL( e.StackTrace, N'' ), NCHAR(13), N'' ), NCHAR(10), 1 )
                   WHERE value LIKE N'%at Rock%' OR value LIKE N'%at RockWeb%' OR value LIKE N'%at com.%' OR value LIKE N'%at ASP.%'
                      OR value LIKE N'%at rocks.%' OR value LIKE N'%at tech.%' OR value LIKE N'%en Rock%' OR value LIKE N'%en RockWeb%'
                   ORDER BY ordinal ) s ), N'' ),
        Ruta = TRANSLATE( LEFT( ISNULL( e.PageUrl, N'' ), CHARINDEX( N'?', ISNULL( e.PageUrl, N'' ) + N'?' ) - 1 ), N'0123456789', N'##########' ),
        Texto = TRANSLATE( LEFT( REPLACE( REPLACE( LEFT( ISNULL( e.Description, N'' ), CHARINDEX( N'@', ISNULL( e.Description, N'' ) + N'@' ) - 1 ), NCHAR(13), N' ' ), NCHAR(10), N' ' ), 220 ), N'0123456789', N'##########' )
    FROM e
    WHERE e.Categoria IS NOT NULL
)
SELECT f.Categoria,
    Antes   = SUM( CASE WHEN f.CreatedDateTime <  @Ventana THEN 1 ELSE 0 END ),
    Despues = SUM( CASE WHEN f.CreatedDateTime >= @Ventana THEN 1 ELSE 0 END ),
    Primera = FORMAT( MIN( f.CreatedDateTime ), 'MM-dd HH:mm' ),
    Ultima  = FORMAT( MAX( f.CreatedDateTime ), 'MM-dd HH:mm' ),
    IdEjemplo = MAX( f.Id ),
    Tipo = f.ExceptionType,
    Source = LEFT( ISNULL( f.Source, N'' ), 60 ),
    Pagina = ISNULL( CAST( f.PageId AS nvarchar(10) ) + N' ' + p.InternalName, N'' ),
    Ruta = LEFT( f.Ruta, 80 ),
    Pila = LEFT( f.Pila, 300 ),
    Texto = MIN( f.Texto )
FROM f
LEFT JOIN [Page] p ON p.Id = f.PageId
GROUP BY f.Categoria, f.ExceptionType, f.Source, f.PageId, p.InternalName, f.Ruta, f.Pila
HAVING SUM( CASE WHEN f.CreatedDateTime >= @Ventana THEN 1 ELSE 0 END ) > 0
ORDER BY f.Categoria, Despues DESC;

PRINT N' ';
PRINT N'== D2. El atributo ExcelTableHtml: de qué workflow es y qué tan grande es el valor que no pasó la validación';
WITH x AS (
    SELECT TOP 5 el.Id, el.CreatedDateTime,
        AttrId = TRY_CAST( SUBSTRING( el.Description, CHARINDEX( N'(id: ', el.Description ) + 5,
                     CHARINDEX( N')', el.Description, CHARINDEX( N'(id: ', el.Description ) ) - CHARINDEX( N'(id: ', el.Description ) - 5 ) AS int ),
        Texto = TRANSLATE( LEFT( REPLACE( REPLACE( el.Description, NCHAR(13), N' ' ), NCHAR(10), N' ' ), 400 ), N'0123456789', N'##########' )
    FROM ExceptionLog el
    WHERE el.CreatedDateTime >= @Desde AND el.Description LIKE N'%ExcelTableHtml%' AND el.Description LIKE N'%(id: %'
    ORDER BY el.Id DESC
)
SELECT x.Id, Cuando = FORMAT( x.CreatedDateTime, 'yyyy-MM-dd HH:mm' ), x.AttrId, a.[Key], a.Name, Tipo = ft.Name,
    a.EntityTypeQualifierColumn, a.EntityTypeQualifierValue,
    WorkflowType = wt.Name, WorkflowTypeActivo = wt.IsActive, x.Texto
FROM x
LEFT JOIN Attribute a ON a.Id = x.AttrId
LEFT JOIN FieldType ft ON ft.Id = a.FieldTypeId
LEFT JOIN WorkflowType wt ON a.EntityTypeQualifierColumn = N'WorkflowTypeId' AND wt.Id = TRY_CAST( a.EntityTypeQualifierValue AS int );

PRINT N' ';
PRINT N'== D3. Workflows de ese tipo desde @Desde: ¿terminan o se quedan a medias? (solo conteos)';
WITH t AS (
    SELECT DISTINCT TRY_CAST( a.EntityTypeQualifierValue AS int ) AS WorkflowTypeId
    FROM ExceptionLog el
    JOIN Attribute a ON a.Id = TRY_CAST( SUBSTRING( el.Description, CHARINDEX( N'(id: ', el.Description ) + 5,
                     CHARINDEX( N')', el.Description, CHARINDEX( N'(id: ', el.Description ) ) - CHARINDEX( N'(id: ', el.Description ) - 5 ) AS int )
    WHERE el.CreatedDateTime >= @Desde AND el.Description LIKE N'%ExcelTableHtml%' AND el.Description LIKE N'%(id: %'
      AND a.EntityTypeQualifierColumn = N'WorkflowTypeId'
)
SELECT wt.Id, wt.Name,
    Periodo = CASE WHEN w.ActivatedDateTime >= @Ventana THEN N'despues' ELSE N'antes' END,
    Workflows = COUNT( w.Id ),
    Terminados = SUM( CASE WHEN w.CompletedDateTime IS NOT NULL THEN 1 ELSE 0 END ),
    Activos = SUM( CASE WHEN w.CompletedDateTime IS NULL THEN 1 ELSE 0 END ),
    Ultimo = FORMAT( MAX( w.ActivatedDateTime ), 'yyyy-MM-dd HH:mm' )
FROM t
JOIN WorkflowType wt ON wt.Id = t.WorkflowTypeId
LEFT JOIN Workflow w ON w.WorkflowTypeId = wt.Id AND w.ActivatedDateTime >= @Desde
GROUP BY wt.Id, wt.Name, CASE WHEN w.ActivatedDateTime >= @Ventana THEN N'despues' ELSE N'antes' END
ORDER BY wt.Id, Periodo;

PRINT N' ';
PRINT N'== D4. Validación de textos en el servidor (Seguridad > EnableServerModelValidation). false o vacío = Rock solo';
PRINT N'--     REGISTRA el aviso de D2 y guarda igual; true = rechaza el valor y el workflow falla';
SELECT EnableServerModelValidation = ISNULL( JSON_VALUE( a.DefaultValue, '$.EnableServerModelValidation' ), N'(no está: false)' )
FROM Attribute a
WHERE a.[Key] = N'core_RockSecuritySettings' AND a.EntityTypeQualifierColumn = N'SystemSetting';

PRINT N' ';
PRINT N'== Fin. Nada se modificó.';
