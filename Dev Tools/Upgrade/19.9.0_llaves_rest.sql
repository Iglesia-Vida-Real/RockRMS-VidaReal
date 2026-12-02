-- 19.9.0_llaves_rest.sql — SOLO LECTURA.
-- La 19.9.0 endurece la autenticación con llave REST (Rock.Rest/Filters/AuthenticateAttribute.cs):
--   * rechaza la llave si su UserLogin no está confirmado (IsConfirmed = 0) o está bloqueado (IsLockedOut = 1);
--   * rechaza la llave si es un «REST user» con la persona en estado Inactivo (el switch Active de la página REST Key).
-- Antes (19.8.1) esas llaves seguían funcionando. Esta consulta lista las llaves que DEJARÍAN de funcionar.
-- Correr en prod antes de la ventana con Invoke-SqlDesdeWeb.ps1. No muestra la llave, solo a quién pertenece.
SET NOCOUNT ON;

DECLARE @RestUser INT = ( SELECT [Id] FROM [DefinedValue] WHERE [Guid] = 'E2261A84-831D-4234-9BE0-4D628BBE751E' ); -- PERSON_RECORD_TYPE_RESTUSER
DECLARE @Inactivo INT = ( SELECT [Id] FROM [DefinedValue] WHERE [Guid] = '1DAD99D5-41A9-4865-8366-F269902B80A4' ); -- PERSON_RECORD_STATUS_INACTIVE

SELECT
    COUNT(*) AS LlavesRest,
    SUM( CASE WHEN ul.[IsConfirmed] = 0 THEN 1 ELSE 0 END ) AS NoConfirmadas,
    SUM( CASE WHEN ul.[IsLockedOut] = 1 THEN 1 ELSE 0 END ) AS Bloqueadas,
    SUM( CASE WHEN p.[RecordTypeValueId] = @RestUser AND p.[RecordStatusValueId] = @Inactivo THEN 1 ELSE 0 END ) AS RestUserInactivas
FROM [UserLogin] ul
JOIN [Person] p ON p.[Id] = ul.[PersonId]
WHERE ul.[ApiKey] IS NOT NULL AND ul.[ApiKey] <> '';

-- Detalle de las que dejarían de funcionar (nombre de la cuenta REST y último uso conocido).
SELECT
    p.[Id] AS PersonId,
    LEFT( ISNULL( p.[LastName], '' ) + ', ' + ISNULL( p.[NickName], '' ), 60 ) AS Cuenta,
    CASE WHEN p.[RecordTypeValueId] = @RestUser THEN 'REST user' ELSE 'Persona' END AS Tipo,
    ul.[IsConfirmed],
    ul.[IsLockedOut],
    CASE WHEN p.[RecordStatusValueId] = @Inactivo THEN 'Inactiva' ELSE 'Activa' END AS Estado,
    CONVERT( varchar(16), ul.[LastLoginDateTime], 120 ) AS UltimoLogin,
    CONVERT( varchar(16), ul.[LastActivityDateTime], 120 ) AS UltimaActividad
FROM [UserLogin] ul
JOIN [Person] p ON p.[Id] = ul.[PersonId]
WHERE ul.[ApiKey] IS NOT NULL AND ul.[ApiKey] <> ''
  AND (    ul.[IsConfirmed] = 0
        OR ul.[IsLockedOut] = 1
        OR ( p.[RecordTypeValueId] = @RestUser AND p.[RecordStatusValueId] = @Inactivo ) )
ORDER BY ul.[LastActivityDateTime] DESC;
