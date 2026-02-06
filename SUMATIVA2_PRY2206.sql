/* ===========================================================
   CASO SBIF – ALL THE BEST
   Procesa Avances y Súper Avances para aporte SBIF
   Año parametrizable en variable v_anno_proceso
   =========================================================== */

-- ============================================================
-- 1. PREPARACIÓN RE-EJECUTABLE
-- ============================================================
BEGIN
   EXECUTE IMMEDIATE 'TRUNCATE TABLE DETALLE_APORTE_SBIF';
   EXECUTE IMMEDIATE 'TRUNCATE TABLE RESUMEN_APORTE_SBIF';
END;
/

-- ============================================================
-- 2. BLOQUE PRINCIPAL PL/SQL
-- ============================================================
SET SERVEROUTPUT ON;

DECLARE
   -- =========================================================
   -- VARIABLE PARAMÉTRICA
   -- NOTA: El año ingresado es el año de las transacciones
   -- =========================================================
   v_anno_proceso     NUMBER := 2025;  -- <-- CAMBIAR AQUÍ EL AÑO A PROCESAR
   
   -- Excepción de usuario
   e_monto_invalido EXCEPTION;
   PRAGMA EXCEPTION_INIT(e_monto_invalido, -20001);
   
   -- VARRAY con tipos de transacción
   TYPE tipo_arr_cod_trans IS VARRAY(2) OF NUMBER;
   arr_cod_trans tipo_arr_cod_trans := tipo_arr_cod_trans(102, 103);
   
   -- Record para cursor principal
   TYPE tipo_reg_trans IS RECORD (
      numrun            CLIENTE.numrun%TYPE,
      dvrun             CLIENTE.dvrun%TYPE,
      nro_tarjeta       TRANSACCION_TARJETA_CLIENTE.nro_tarjeta%TYPE,
      nro_transaccion   TRANSACCION_TARJETA_CLIENTE.nro_transaccion%TYPE,
      fecha_transaccion TRANSACCION_TARJETA_CLIENTE.fecha_transaccion%TYPE,
      tipo_transaccion  TIPO_TRANSACCION_TARJETA.nombre_tptran_tarjeta%TYPE,
      monto_transaccion TRANSACCION_TARJETA_CLIENTE.monto_transaccion%TYPE,
      tasa_interes      TIPO_TRANSACCION_TARJETA.tasaint_tptran_tarjeta%TYPE
   );
   reg_trans tipo_reg_trans;
   
   -- Record y colección para resumen
   TYPE tipo_reg_resumen IS RECORD (
      mes_anno           VARCHAR2(6),
      tipo_transaccion   VARCHAR2(40),
      monto_acumulado    NUMBER,
      aporte_acumulado   NUMBER
   );
   TYPE tipo_tab_resumen IS TABLE OF tipo_reg_resumen;
   v_resumen tipo_tab_resumen := tipo_tab_resumen();
   
   -- Variables de trabajo
   v_monto_total      NUMBER;
   v_porc_aporte      TRAMO_APORTE_SBIF.porc_aporte_sbif%TYPE;
   v_aporte_sbif      NUMBER;
   v_mes_anno         VARCHAR2(6);
   v_encontrado       BOOLEAN;
   v_indice           PLS_INTEGER;
   v_total_esperado   PLS_INTEGER := 0;
   v_procesados       PLS_INTEGER := 0;
   
   -- Cursor explícito con parámetro
   CURSOR cur_transacciones(p_anno NUMBER) IS
      SELECT c.numrun, c.dvrun, t.nro_tarjeta, t.nro_transaccion,
             t.fecha_transaccion, tt.nombre_tptran_tarjeta,
             t.monto_transaccion, tt.tasaint_tptran_tarjeta
      FROM   TRANSACCION_TARJETA_CLIENTE t
             JOIN TARJETA_CLIENTE tc ON (t.nro_tarjeta = tc.nro_tarjeta)
             JOIN CLIENTE c ON (tc.numrun = c.numrun)
             JOIN TIPO_TRANSACCION_TARJETA tt ON (t.cod_tptran_tarjeta = tt.cod_tptran_tarjeta)
      WHERE  EXTRACT(YEAR FROM t.fecha_transaccion) = p_anno
      AND    t.cod_tptran_tarjeta IN (102, 103)
      ORDER  BY t.fecha_transaccion, c.numrun;
   
BEGIN
   DBMS_OUTPUT.PUT_LINE('========================================');
   DBMS_OUTPUT.PUT_LINE('PROCESANDO AÑO: ' || v_anno_proceso);
   DBMS_OUTPUT.PUT_LINE('========================================');
   
   -- Validar año ingresado
   IF v_anno_proceso IS NULL OR v_anno_proceso < 2000 OR v_anno_proceso > 2100 THEN
      DBMS_OUTPUT.PUT_LINE('ERROR: Año inválido. Debe estar entre 2000 y 2100.');
      RETURN;
   END IF;
   
   -- Contar registros a procesar
   SELECT COUNT(*) INTO v_total_esperado
   FROM   TRANSACCION_TARJETA_CLIENTE
   WHERE  EXTRACT(YEAR FROM fecha_transaccion) = v_anno_proceso
   AND    cod_tptran_tarjeta IN (102, 103);
   
   DBMS_OUTPUT.PUT_LINE('Total de transacciones a procesar: ' || v_total_esperado);
   
   IF v_total_esperado = 0 THEN
      DBMS_OUTPUT.PUT_LINE('ADVERTENCIA: No hay transacciones de Avance/Super Avance para el año ' || v_anno_proceso);
      DBMS_OUTPUT.PUT_LINE('Verifique que existan datos en TRANSACCION_TARJETA_CLIENTE');
      RETURN;
   END IF;
   
   -- Procesar cursor
   OPEN cur_transacciones(v_anno_proceso);
   
   LOOP
      FETCH cur_transacciones INTO reg_trans;
      EXIT WHEN cur_transacciones%NOTFOUND;
      
      v_procesados := v_procesados + 1;
      
      -- Mostrar progreso cada 5 registros
      IF MOD(v_procesados, 5) = 0 THEN
         DBMS_OUTPUT.PUT_LINE('Procesando... ' || v_procesados || ' de ' || v_total_esperado);
      END IF;
      
      -- Bloque anidado para manejo de excepciones por registro
      BEGIN
         -- Validar monto positivo 
         IF reg_trans.monto_transaccion <= 0 THEN
            RAISE_APPLICATION_ERROR(-20001, 'Monto inválido: ' || reg_trans.monto_transaccion);
         END IF;
         
         -- Calcular monto total con intereses 
         v_monto_total := ROUND(reg_trans.monto_transaccion * (1 + reg_trans.tasa_interes));
         
         -- Buscar porcentaje de aporte según tramo
         BEGIN
            SELECT porc_aporte_sbif INTO v_porc_aporte
            FROM   TRAMO_APORTE_SBIF
            WHERE  v_monto_total BETWEEN tramo_inf_av_sav AND tramo_sup_av_sav;
         EXCEPTION
            -- Excepción predefinida NO_DATA_FOUND
            WHEN NO_DATA_FOUND THEN
               DBMS_OUTPUT.PUT_LINE('  -> Sin tramo para monto ' || v_monto_total || ', usando 0%');
               v_porc_aporte := 0;
         END;
         
         -- Calcular aporte SBIF
         v_aporte_sbif := ROUND(v_monto_total * v_porc_aporte / 100);
         
         -- Insertar en DETALLE
         INSERT INTO DETALLE_APORTE_SBIF (
            numrun, dvrun, nro_tarjeta, nro_transaccion,
            fecha_transaccion, tipo_transaccion, monto_transaccion, aporte_sbif
         ) VALUES (
            reg_trans.numrun, reg_trans.dvrun, reg_trans.nro_tarjeta,
            reg_trans.nro_transaccion, reg_trans.fecha_transaccion,
            reg_trans.tipo_transaccion, reg_trans.monto_transaccion,
            v_aporte_sbif
         );
         
         -- Acumular en colección para RESUMEN 
         v_mes_anno := TO_CHAR(reg_trans.fecha_transaccion, 'MMYYYY');
         v_encontrado := FALSE;
         
         FOR i IN 1..v_resumen.COUNT LOOP
            IF v_resumen(i).mes_anno = v_mes_anno 
               AND v_resumen(i).tipo_transaccion = reg_trans.tipo_transaccion THEN
               v_resumen(i).monto_acumulado := v_resumen(i).monto_acumulado + v_monto_total;
               v_resumen(i).aporte_acumulado := v_resumen(i).aporte_acumulado + v_aporte_sbif;
               v_encontrado := TRUE;
               EXIT;
            END IF;
         END LOOP;
         
         IF NOT v_encontrado THEN
            v_resumen.EXTEND;
            v_indice := v_resumen.COUNT;
            v_resumen(v_indice).mes_anno := v_mes_anno;
            v_resumen(v_indice).tipo_transaccion := reg_trans.tipo_transaccion;
            v_resumen(v_indice).monto_acumulado := v_monto_total;
            v_resumen(v_indice).aporte_acumulado := v_aporte_sbif;
         END IF;
         
      EXCEPTION
         -- Excepción no predefinida DUP_VAL_ON_INDEX
         WHEN DUP_VAL_ON_INDEX THEN
            DBMS_OUTPUT.PUT_LINE('ERROR DUP_VAL_ON_INDEX: Tarjeta ' || 
                                reg_trans.nro_tarjeta || ', Trans ' || reg_trans.nro_transaccion);
         
         -- Excepción de usuario
         WHEN e_monto_invalido THEN
            DBMS_OUTPUT.PUT_LINE('ERROR MONTO_INVALIDO: ' || SQLERRM);
         
         WHEN OTHERS THEN
            DBMS_OUTPUT.PUT_LINE('ERROR INESPERADO: ' || SQLERRM);
      END;
      
   END LOOP;
   
   CLOSE cur_transacciones;
   
   DBMS_OUTPUT.PUT_LINE('========================================');
   DBMS_OUTPUT.PUT_LINE('Registros procesados: ' || v_procesados);
   DBMS_OUTPUT.PUT_LINE('Registros en resumen: ' || v_resumen.COUNT);
   DBMS_OUTPUT.PUT_LINE('========================================');
   
   -- Volcar colección RESUMEN a tabla
   FOR i IN 1..v_resumen.COUNT LOOP
      INSERT INTO RESUMEN_APORTE_SBIF (
         mes_anno, tipo_transaccion, monto_total_transacciones, aporte_total_abif
      ) VALUES (
         v_resumen(i).mes_anno, v_resumen(i).tipo_transaccion,
         v_resumen(i).monto_acumulado, v_resumen(i).aporte_acumulado
      );
   END LOOP;
   
   -- Control transaccional
   IF v_procesados = v_total_esperado THEN
      COMMIT;
      DBMS_OUTPUT.PUT_LINE('COMMIT OK: Proceso completado exitosamente.');
   ELSE
      ROLLBACK;
      DBMS_OUTPUT.PUT_LINE('ROLLBACK: Discrepancia en conteo.');
      DBMS_OUTPUT.PUT_LINE('Esperados: ' || v_total_esperado || ', Procesados: ' || v_procesados);
   END IF;
   
EXCEPTION
   WHEN OTHERS THEN
      ROLLBACK;
      DBMS_OUTPUT.PUT_LINE('ERROR CRÍTICO DEL BLOQUE: ' || SQLERRM);
      DBMS_OUTPUT.PUT_LINE('SQLCODE: ' || SQLCODE);
END;
/

-- ============================================================
-- 3. VALIDACIÓN FINAL
-- ============================================================
-- Verificar DETALLE: orden por fecha_transaccion ASC, numrun ASC
SELECT * FROM DETALLE_APORTE_SBIF 
ORDER BY fecha_transaccion, numrun;

-- Verificar RESUMEN: orden por mes_anno ASC, tipo_transaccion ASC  
SELECT * FROM RESUMEN_APORTE_SBIF 
ORDER BY mes_anno, tipo_transaccion;