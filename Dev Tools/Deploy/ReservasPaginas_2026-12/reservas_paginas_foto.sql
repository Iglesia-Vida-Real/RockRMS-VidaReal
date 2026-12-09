/*
    Foto de SOLO LECTURA para el despliegue de las dos páginas de reserva (2026-12): se corre antes de la ventana,
    después de copiar el kit y después de configurar las páginas, y se comparan.

    En prod: Invoke-SqlDesdeWeb.ps1 -Archivo .\reservas_paginas_foto.sql (resultado en el Escritorio).
    En dev:  sqlcmd -S . -d Rock19Test -E -I -f 65001 -W -s "|" -i reservas_paginas_foto.sql

    Solo SELECT y PRINT; lee sin bloqueos. Sin nombres de personas, correos ni teléfonos: conteos, Ids técnicos y
    nombres de páginas.

    Qué se espera:
      - Antes de configurar: las páginas con el bloque = solo la 860; el atributo «ReservationMode» puede no existir
        todavía (Rock lo registra al cargar el DLL nuevo).
      - Después de configurar: 1 página nueva (copia de la 860), 1 bloque nuevo, sus valores de atributo y 2 reglas de
        seguridad iguales a las de la 860; la 860 con ReservationMode = Sunday y la nueva con Special.
      - Las reservas por estado no cambian por el despliegue (solo por el uso normal del sitio).
*/
SET NOCOUNT ON;
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

PRINT 'Foto de solo lectura - páginas de reserva - ' + CONVERT(varchar(19), GETDATE(), 120);

PRINT '';
PRINT '1. Últimos Id y filas de las tablas que toca la configuración de páginas';
SELECT 'Page' AS Tabla, MAX(Id) AS UltimoId, COUNT(*) AS Filas FROM dbo.[Page]
UNION ALL SELECT 'Block', MAX(Id), COUNT(*) FROM dbo.Block
UNION ALL SELECT 'Attribute', MAX(Id), COUNT(*) FROM dbo.Attribute
UNION ALL SELECT 'AttributeValue', MAX(Id), COUNT(*) FROM dbo.AttributeValue
UNION ALL SELECT 'Auth', MAX(Id), COUNT(*) FROM dbo.Auth
UNION ALL SELECT 'PageRoute', MAX(Id), COUNT(*) FROM dbo.PageRoute;

DECLARE @BlockTypeId int = (
    SELECT TOP 1 bt.Id
    FROM dbo.BlockType bt
    INNER JOIN dbo.EntityType et ON et.Id = bt.EntityTypeId
    WHERE et.Name = 'Rock.Blocks.QREVENT.SundayServiceRegistration' );
DECLARE @BlockEntityTypeId int = ( SELECT Id FROM dbo.EntityType WHERE Name = 'Rock.Model.Block' );
DECLARE @PageEntityTypeId int = ( SELECT Id FROM dbo.EntityType WHERE Name = 'Rock.Model.Page' );

PRINT '';
PRINT '2. Atributos del bloque de reservas (ReservationMode aparece cuando Rock carga el DLL nuevo)';
SELECT a.Id, a.[Key], a.Name, a.DefaultValue, a.CreatedDateTime
FROM dbo.Attribute a
WHERE a.EntityTypeId = @BlockEntityTypeId
  AND a.EntityTypeQualifierColumn = 'BlockTypeId'
  AND a.EntityTypeQualifierValue = CAST(@BlockTypeId AS varchar(20))
ORDER BY a.[Order], a.Id;

PRINT '';
PRINT '3. Páginas con el bloque de reservas y sus ajustes (vacío = valor por omisión: Todos)';
SELECT p.Id AS PageId, p.InternalName, p.ParentPageId, p.LayoutId, b.Id AS BlockId,
       ( SELECT av.Value FROM dbo.AttributeValue av INNER JOIN dbo.Attribute a ON a.Id = av.AttributeId
         WHERE av.EntityId = b.Id AND a.EntityTypeId = @BlockEntityTypeId AND a.[Key] = 'ReservationMode'
           AND a.EntityTypeQualifierValue = CAST(@BlockTypeId AS varchar(20)) ) AS ReservationMode,
       ( SELECT av.Value FROM dbo.AttributeValue av INNER JOIN dbo.Attribute a ON a.Id = av.AttributeId
         WHERE av.EntityId = b.Id AND a.EntityTypeId = @BlockEntityTypeId AND a.[Key] = 'ConfirmationWorkflow'
           AND a.EntityTypeQualifierValue = CAST(@BlockTypeId AS varchar(20)) ) AS ConfirmationWorkflow
FROM dbo.Block b
INNER JOIN dbo.[Page] p ON p.Id = b.PageId
WHERE b.BlockTypeId = @BlockTypeId
ORDER BY p.Id;

PRINT '';
PRINT '4. Seguridad de esas páginas (deben ser iguales: View permitir a autenticados, denegar a todos)';
SELECT au.EntityId AS PageId, au.[Order], au.Action, au.AllowOrDeny, au.SpecialRole, au.GroupId
FROM dbo.Auth au
WHERE au.EntityTypeId = @PageEntityTypeId
  AND au.EntityId IN ( SELECT b.PageId FROM dbo.Block b WHERE b.BlockTypeId = @BlockTypeId )
ORDER BY au.EntityId, au.Action, au.[Order];

PRINT '';
PRINT '5. Reservas por estado (1 activa, 2 cancelada, 3 ingresada) y cuántas son de servicios especiales';
SELECT CAST(r.Status AS int) AS Estado, COUNT(*) AS Reservas,
       SUM(CASE WHEN r.SpecialDate IS NULL THEN 0 ELSE 1 END) AS DeEspeciales
FROM dbo.SundayServiceReservation r
GROUP BY r.Status
ORDER BY r.Status;

PRINT '';
PRINT '6. Reservas activas de hoy en adelante, por día (especial entre semana = página de especiales)';
SELECT sl.OccurrenceDate, DATENAME(weekday, sl.OccurrenceDate) AS Dia,
       SUM(CASE WHEN r.SpecialDate IS NULL THEN 1 ELSE 0 END) AS Normales,
       SUM(CASE WHEN r.SpecialDate IS NULL THEN 0 ELSE 1 END) AS Especiales
FROM dbo.SundayServiceReservation r
INNER JOIN dbo.SundayServiceSlot sl ON sl.Id = r.SlotId
WHERE r.Status = 1 AND sl.OccurrenceDate >= CAST(GETDATE() AS date)
GROUP BY sl.OccurrenceDate
ORDER BY sl.OccurrenceDate;

PRINT '';
PRINT '7. Errores de las últimas 24 h que mencionan el bloque de reservas (0 es lo esperado)';
SELECT COUNT(*) AS Errores, MAX(e.CreatedDateTime) AS Ultimo
FROM dbo.ExceptionLog e
WHERE e.CreatedDateTime >= DATEADD(hour, -24, GETDATE())
  AND ( e.Description LIKE '%SundayServiceRegistration%' OR e.StackTrace LIKE '%SundayServiceRegistration%' );

PRINT '';
PRINT 'FIN de la foto (solo lectura).';
