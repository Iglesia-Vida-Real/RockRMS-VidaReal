/*
    Diagnóstico de SOLO LECTURA (2026-12-09). Entre la foto de las 14:37 y la de las 14:43 la tabla Block bajó de
    1434 a 1433 filas con el mismo último Id (2277): se borró un bloque existente. El despliegue no borra bloques; la
    sospecha es un job de Rock que corrió al reiniciar el sitio (14:41). Esto busca cuál fue y quién lo hizo.

    En prod: Invoke-SqlDesdeWeb.ps1 -Archivo .\reservas_paginas_bloque_faltante.sql
    Solo SELECT; sin datos de personas.
*/
SET NOCOUNT ON;
SET TRANSACTION ISOLATION LEVEL READ UNCOMMITTED;

DECLARE @Desde datetime = '2026-12-09 14:30';
DECLARE @BlockEntityTypeId int = ( SELECT Id FROM dbo.EntityType WHERE Name = 'Rock.Model.Block' );

PRINT 'Diagnóstico del bloque faltante - ' + CONVERT(varchar(19), GETDATE(), 120);

PRINT '';
PRINT '1. Bloques: filas y último Id (a las 14:37 eran 1434 y 2277; a las 14:43, 1433 y 2277)';
SELECT COUNT(*) AS Filas, MAX(Id) AS UltimoId FROM dbo.Block;

PRINT '';
PRINT '2. Valores de atributo que quedaron de bloques que ya no existen (los 15 de Id de bloque más alto)';
SELECT TOP 15 av.EntityId AS BlockIdBorrado, a.[Key], a.EntityTypeQualifierColumn, a.EntityTypeQualifierValue,
       bt.Name AS TipoDeBloque, av.ModifiedDateTime
FROM dbo.AttributeValue av
INNER JOIN dbo.Attribute a ON a.Id = av.AttributeId
LEFT JOIN dbo.BlockType bt ON a.EntityTypeQualifierColumn = 'BlockTypeId' AND CAST(bt.Id AS varchar(20)) = a.EntityTypeQualifierValue
WHERE a.EntityTypeId = @BlockEntityTypeId
  AND NOT EXISTS ( SELECT 1 FROM dbo.Block b WHERE b.Id = av.EntityId )
ORDER BY av.EntityId DESC;

PRINT '';
PRINT '3. Reglas de seguridad que quedaron de bloques que ya no existen';
SELECT TOP 10 au.EntityId AS BlockIdBorrado, au.Action, au.AllowOrDeny, au.ModifiedDateTime
FROM dbo.Auth au
WHERE au.EntityTypeId = @BlockEntityTypeId
  AND NOT EXISTS ( SELECT 1 FROM dbo.Block b WHERE b.Id = au.EntityId )
ORDER BY au.EntityId DESC;

PRINT '';
PRINT '4. Jobs que corrieron desde las 14:30';
SELECT j.Id, j.Name, j.Class, j.IsActive, j.LastRunDateTime, j.LastStatus,
       LEFT(REPLACE(REPLACE(ISNULL(j.LastStatusMessage, ''), CHAR(13), ' '), CHAR(10), ' '), 300) AS Mensaje
FROM dbo.ServiceJob j
WHERE j.LastRunDateTime >= @Desde
ORDER BY j.LastRunDateTime;

PRINT '';
PRINT '5. Historial de jobs desde las 14:30 (incluye jobs que se borran solos al terminar)';
SELECT h.ServiceJobId, ( SELECT j.Name FROM dbo.ServiceJob j WHERE j.Id = h.ServiceJobId ) AS Job, h.StartDateTime, h.StopDateTime, h.Status,
       LEFT(REPLACE(REPLACE(ISNULL(h.StatusMessage, ''), CHAR(13), ' '), CHAR(10), ' '), 300) AS Mensaje
FROM dbo.ServiceJobHistory h
WHERE h.StartDateTime >= @Desde
ORDER BY h.StartDateTime;

PRINT '';
PRINT '6. Jobs de actualización de Rock que siguen pendientes';
SELECT j.Id, j.Name, j.Class, j.IsActive, j.CronExpression, j.LastRunDateTime, j.LastStatus
FROM dbo.ServiceJob j
WHERE j.Class LIKE 'Rock.Jobs.PostV%' OR j.Name LIKE '%Update Helper%' OR j.Name LIKE '%Data Migrations%'
ORDER BY j.Id;

PRINT '';
PRINT '7. Bloques y páginas modificados desde las 14:30 (para ver si alguien editaba en Admin)';
SELECT 'Block' AS Tabla, b.Id, b.PageId, b.LayoutId, b.Name, b.ModifiedDateTime, b.ModifiedByPersonAliasId
FROM dbo.Block b WHERE b.ModifiedDateTime >= @Desde
UNION ALL
SELECT 'Page', p.Id, p.ParentPageId, p.LayoutId, p.InternalName, p.ModifiedDateTime, p.ModifiedByPersonAliasId
FROM dbo.[Page] p WHERE p.ModifiedDateTime >= @Desde
ORDER BY 6;

PRINT '';
PRINT '8. Errores desde las 14:30 (cuántos y los 10 últimos, solo tipo y origen)';
SELECT COUNT(*) AS Errores FROM dbo.ExceptionLog e WHERE e.CreatedDateTime >= @Desde;
SELECT TOP 10 e.Id, e.CreatedDateTime, e.ExceptionType, LEFT(e.Source, 80) AS Origen, LEFT(e.PageUrl, 80) AS Pagina,
       LEFT(REPLACE(REPLACE(ISNULL(e.Description, ''), CHAR(13), ' '), CHAR(10), ' '), 200) AS Descripcion
FROM dbo.ExceptionLog e
WHERE e.CreatedDateTime >= @Desde
ORDER BY e.Id DESC;

PRINT '';
PRINT 'FIN del diagnóstico (solo lectura).';
