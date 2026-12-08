/* ================================================================
   1. SINÓNIMOS PRIVADOS
   ================================================================ */
CREATE OR REPLACE SYNONYM S_TRABAJADOR
    FOR PRY2205_S7.TRABAJADOR;

CREATE OR REPLACE SYNONYM S_BONO_ANTIGUEDAD
    FOR PRY2205_S7.BONO_ANTIGUEDAD;

CREATE OR REPLACE SYNONYM S_TICKETS_CONCIERTO
    FOR PRY2205_S7.TICKETS_CONCIERTO;

CREATE OR REPLACE SYNONYM S_BONO_ESCOLAR
    FOR PRY2205_S7.BONO_ESCOLAR;

/* La secuencia viene creada por el script de esquema. Este bloque la crea
   solo si falta, respetando el inicio 100 y el incremento de 10. */
DECLARE
    v_existe NUMBER;
BEGIN
    SELECT COUNT(*)
      INTO v_existe
      FROM USER_SEQUENCES
     WHERE SEQUENCE_NAME = 'SEQ_DET_BONIF';

    IF v_existe = 0 THEN
        EXECUTE IMMEDIATE
            'CREATE SEQUENCE SEQ_DET_BONIF START WITH 100 INCREMENT BY 10';
    END IF;
END;
/

/* ================================================================
   2. CASO 1: SIMULACIÓN E INSERT DE BONIFICACIONES
   Una fila por ticket; los trabajadores sin tickets se conservan
   mediante LEFT JOIN y se muestran con NUM_TICKET = 'No hay info'.
   Ejecutar este INSERT solo una vez para evitar duplicar el reporte.
   ================================================================ */
INSERT INTO DETALLE_BONIFICACIONES_TRABAJADOR
    (NUM, RUT, NOMBRE_TRABAJADOR, SUELDO_BASE, NUM_TICKET, DIRECCION,
     SISTEMA_SALUD, MONTO, BONIF_X_TICKET, SIMULACION_X_TICKET,
     SIMULACION_ANTIGUEDAD)
SELECT
    SEQ_DET_BONIF.NEXTVAL,
    TO_CHAR(t.NUMRUT, 'FM99G999G999', 'NLS_NUMERIC_CHARACTERS='',.''')
        || '-' || t.DVRUT,
    INITCAP(t.NOMBRE || ' ' || t.APPATERNO || ' ' || t.APMATERNO),
    '$' || TO_CHAR(t.SUELDO_BASE, 'FM999G999G999G990',
                   'NLS_NUMERIC_CHARACTERS='',.'''),
    NVL(TO_CHAR(tc.NRO_TICKET), 'No hay info'),
    t.DIRECCION,
    i.NOMBRE_ISAPRE,
    '$' || TO_CHAR(NVL(tc.MONTO_TICKET, 0), 'FM999G999G999G990',
                   'NLS_NUMERIC_CHARACTERS='',.'''),
    '$' || TO_CHAR(
        ROUND(NVL(tc.MONTO_TICKET, 0) *
            CASE
                WHEN tc.NRO_TICKET IS NULL THEN 0
                WHEN tc.MONTO_TICKET <= 50000 THEN 0
                WHEN tc.MONTO_TICKET <= 100000 THEN 0.05
                ELSE 0.07
            END),
        'FM999G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.'''),
    '$' || TO_CHAR(
        t.SUELDO_BASE + ROUND(NVL(tc.MONTO_TICKET, 0) *
            CASE
                WHEN tc.NRO_TICKET IS NULL THEN 0
                WHEN tc.MONTO_TICKET <= 50000 THEN 0
                WHEN tc.MONTO_TICKET <= 100000 THEN 0.05
                ELSE 0.07
            END),
        'FM999G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.'''),
    '$' || TO_CHAR(
        ROUND(t.SUELDO_BASE * (1 + NVL(ba.PORCENTAJE, 0))),
        'FM999G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.''')
FROM S_TRABAJADOR t
JOIN ISAPRE i
    ON i.COD_ISAPRE = t.COD_ISAPRE
LEFT JOIN S_TICKETS_CONCIERTO tc
    ON tc.NUMRUT_T = t.NUMRUT
LEFT JOIN S_BONO_ANTIGUEDAD ba
    ON TRUNC(MONTHS_BETWEEN(SYSDATE, t.FECING) / 12)
       BETWEEN ba.LIMITE_INFERIOR AND ba.LIMITE_SUPERIOR
WHERE i.PORC_DESCTO_ISAPRE > 4
  AND TRUNC(MONTHS_BETWEEN(SYSDATE, t.FECNAC) / 12) < 50
ORDER BY NVL(tc.MONTO_TICKET, 0) DESC,
         t.NOMBRE || ' ' || t.APPATERNO || ' ' || t.APMATERNO ASC;

COMMIT;

/* Revisión del reporte insertado, ordenado numéricamente por monto. */
SELECT NUM, RUT, NOMBRE_TRABAJADOR, SUELDO_BASE, NUM_TICKET, DIRECCION,
       SISTEMA_SALUD, MONTO, BONIF_X_TICKET, SIMULACION_X_TICKET,
       SIMULACION_ANTIGUEDAD
FROM DETALLE_BONIFICACIONES_TRABAJADOR
ORDER BY TO_NUMBER(REPLACE(REPLACE(MONTO, '$', ''), '.', '')) DESC,
         NOMBRE_TRABAJADOR ASC;

/* ================================================================
   3. CASO 2 - ETAPA 1: VISTA DE AUMENTOS POR ESTUDIOS
   Incluye cajeros y, además, trabajadores con una o dos cargas.
   La subconsulta agrupa las cargas familiares por trabajador.
   ================================================================ */
CREATE OR REPLACE VIEW V_AUMENTOS_ESTUDIOS AS
SELECT
    TO_CHAR(t.NUMRUT, 'FM99G999G999', 'NLS_NUMERIC_CHARACTERS='',.''')
        AS RUT_TRABAJADOR,
    INITCAP(t.NOMBRE || ' ' || t.APPATERNO || ' ' || t.APMATERNO)
        AS TRABAJADOR,
    be.DESCRIP AS DESCRIP,
    LPAD(TO_CHAR(NVL(be.PORC_BONO, 0)), 7, '0') AS PCT_ESTUDIOS,
    TO_CHAR(t.SUELDO_BASE, 'FM9999999990') AS SUELDO_ACTUAL,
    TO_CHAR(ROUND(t.SUELDO_BASE * NVL(be.PORC_BONO, 0) / 100),
            'FM9999999990') AS AUMENTO,
    '$' || TO_CHAR(
        t.SUELDO_BASE + ROUND(t.SUELDO_BASE * NVL(be.PORC_BONO, 0) / 100),
        'FM999G999G999G990', 'NLS_NUMERIC_CHARACTERS='',.''')
        AS SUELDO_AUMENTADO
FROM S_TRABAJADOR t
JOIN S_BONO_ESCOLAR be
    ON be.ID_ESCOLAR = t.ID_ESCOLARIDAD_T
JOIN TIPO_TRABAJADOR tt
    ON tt.ID_CATEGORIA = t.ID_CATEGORIA_T
LEFT JOIN (
    SELECT NUMRUT_T, COUNT(*) AS NUM_CARGAS
    FROM ASIGNACION_FAMILIAR
    GROUP BY NUMRUT_T
) af
    ON af.NUMRUT_T = t.NUMRUT
WHERE UPPER(tt.DESC_CATEGORIA) = 'CAJERO'
   OR NVL(af.NUM_CARGAS, 0) IN (1, 2);

/* Consulta de la vista según el formato de la actividad. */
SELECT RUT_TRABAJADOR, TRABAJADOR, DESCRIP, PCT_ESTUDIOS,
       SUELDO_ACTUAL, AUMENTO, SUELDO_AUMENTADO
FROM V_AUMENTOS_ESTUDIOS
ORDER BY 4 ASC, 1 ASC;

/* ================================================================
   4. CASO 2 - ETAPA 2: ÍNDICES PARA APELLIDO MATERNO
   ================================================================ */

/* Consulta por apellido materno sin función. */
SELECT t.NUMRUT, t.APPATERNO, t.APMATERNO, i.NOMBRE_ISAPRE
FROM TRABAJADOR t
JOIN ISAPRE i ON i.COD_ISAPRE = t.COD_ISAPRE
WHERE t.APMATERNO = 'CASTILLO';

/* Índice B-Tree para la búsqueda directa. */
CREATE INDEX IDX_TRAB_APMATERNO
    ON TRABAJADOR (APMATERNO);

/* Consulta que aplica UPPER a la columna. */
SELECT t.NUMRUT, t.APPATERNO, t.APMATERNO, i.NOMBRE_ISAPRE
FROM TRABAJADOR t
JOIN ISAPRE i ON i.COD_ISAPRE = t.COD_ISAPRE
WHERE UPPER(t.APMATERNO) = 'CASTILLO';

/* Índice basado en función para la búsqueda con UPPER. */
CREATE INDEX IDX_TRAB_UPPER_APMATERNO
    ON TRABAJADOR (UPPER(APMATERNO));

/* ================================================================
   FIN DEL SCRIPT
   ================================================================ */
