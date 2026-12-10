package com.almacen.warnes.modulo_analitica.service;

import com.almacen.warnes.modulo_analitica.dto.*;
import com.almacen.warnes.modulo_analitica.repository.ReporteRepository;
import com.almacen.warnes.modulo_notificaciones.service.NotificacionService;
import com.almacen.warnes.modulo_seguridad.dto.SesionDTO;
import com.almacen.warnes.modulo_seguridad.model.Usuario;
import com.almacen.warnes.modulo_seguridad.repository.SesionRepository;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.util.*;

@Slf4j
@Service
@RequiredArgsConstructor
public class ReporteService {

    private final ReporteRepository reporteRepository;
    private final SesionRepository sesionRepository;
    private final NotificacionService notificacionService;
    private final ObjectMapper objectMapper;

    /**
     * Devuelve el resumen del turno activo para el cajero autenticado.
     */
    public Optional<ArqueoResumenTurnoDTO> obtenerResumenTurno(Integer usuarioId) {
        return reporteRepository.obtenerResumenTurno(usuarioId);
    }

    /**
     * Registra el arqueo de caja del turno, consolida movimientos en Opción B y cierra la sesión atómicamente.
     */
    @Transactional
    public Integer registrarArqueo(RegistrarArqueoDTO dto, Usuario usuarioAutenticado) {
        Integer usuarioId = usuarioAutenticado.getUsuarioId();
        Integer sucursalId = usuarioAutenticado.getSucursalId();

        if (sucursalId == null || sucursalId <= 0) {
            throw new IllegalStateException("El cajero no tiene una sucursal asignada válida.");
        }

        // 1. Determinar el sesionId
        Integer sesionId = dto.getSesionId();
        if (sesionId == null) {
            Optional<SesionDTO> sesionActiva = sesionRepository.obtenerSesionActiva(usuarioId);
            if (sesionActiva.isEmpty()) {
                throw new IllegalStateException("No existe una sesión o turno activo abierto para el usuario " + usuarioId);
            }
            sesionId = sesionActiva.get().getSesionId();
        }

        log.info("Iniciando registro de arqueo para sesionId: {}, usuarioId: {}, sucursalId: {}",
                sesionId, usuarioId, sucursalId);

        // Consultar resumen del turno ANTES de ejecutar el SP (el SP cierra la sesión activa)
        Optional<ArqueoResumenTurnoDTO> resumenPrevio = reporteRepository.obtenerResumenTurno(usuarioId);
        if (usuarioAutenticado.getRolId() != null && usuarioAutenticado.getRolId() == 1) {
            if (resumenPrevio.isEmpty()) {
                throw new IllegalStateException("No existe una sesión abierta activa para realizar el arqueo.");
            }
            if (!Boolean.TRUE.equals(resumenPrevio.get().getCajaHabilitada())
                    || resumenPrevio.get().getMontoInicial() == null) {
                throw new IllegalStateException("La caja aún no tiene monto inicial asignado por un supervisor o propietario.");
            }
        }

        if (dto.getMontoFinal() == null || dto.getMontoFinal().compareTo(BigDecimal.ZERO) < 0) {
            throw new IllegalArgumentException("El monto final en efectivo declarado debe ser mayor o igual a 0.00.");
        }

        // El arqueo de turno NO permite agregar entradas ni salidas manuales libres:
        // las entradas provienen únicamente de las ventas del sistema y los movimientos auditados de caja.
        BigDecimal montoInicial = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getMontoInicial)
                .orElse(dto.getMontoBase() != null ? dto.getMontoBase() : BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal ventasEfectivo = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getTotalVentasEfectivo)
                .orElse(BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal ventasQr = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getTotalVentasQr)
                .orElse(BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal ventasTarjeta = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getTotalVentasTarjeta)
                .orElse(BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal movEntradasEfectivo = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getTotalMovimientosEntradaEfectivo)
                .orElse(BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal movSalidasEfectivo = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getTotalMovimientosSalidaEfectivo)
                .orElse(BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);

        BigDecimal entradasEfArqueoExacto = BigDecimal.ZERO.setScale(2, RoundingMode.HALF_UP);
        BigDecimal salidasEfArqueoExacto = BigDecimal.ZERO.setScale(2, RoundingMode.HALF_UP);
        BigDecimal montoFinalExacto = dto.getMontoFinal().setScale(2, RoundingMode.HALF_UP);

        BigDecimal efectivoEsperado = montoInicial
                .add(ventasEfectivo)
                .add(movEntradasEfectivo)
                .subtract(movSalidasEfectivo)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal diferencia = montoFinalExacto.subtract(efectivoEsperado).setScale(2, RoundingMode.HALF_UP);

        // 2. Construir entradas exclusivamente con las ventas reales del turno (solo lectura)
        List<Map<String, Object>> entradasList = new ArrayList<>();
        if (ventasEfectivo.compareTo(BigDecimal.ZERO) > 0) {
            Map<String, Object> map = new HashMap<>();
            map.put("tipo_entrada", 1);
            map.put("monto", ventasEfectivo);
            map.put("descripcion", "Ventas en Efectivo (Sistema)");
            entradasList.add(map);
        }
        if (ventasQr.compareTo(BigDecimal.ZERO) > 0) {
            Map<String, Object> map = new HashMap<>();
            map.put("tipo_entrada", 2);
            map.put("monto", ventasQr);
            map.put("descripcion", "Ventas por QR (Digital)");
            entradasList.add(map);
        }
        if (ventasTarjeta.compareTo(BigDecimal.ZERO) > 0) {
            Map<String, Object> map = new HashMap<>();
            map.put("tipo_entrada", 3);
            map.put("monto", ventasTarjeta);
            map.put("descripcion", "Ventas con Tarjeta (POS)");
            entradasList.add(map);
        }

        // 3. Sin salidas libres en arqueo; las salidas del turno se sellan automáticamente desde Movimientos de Caja
        List<Map<String, Object>> salidasList = new ArrayList<>();

        BigDecimal movEntradasTotal = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getTotalMovimientosEntrada)
                .orElse(BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal movSalidasTotal = resumenPrevio
                .map(ArqueoResumenTurnoDTO::getTotalMovimientosSalida)
                .orElse(BigDecimal.ZERO)
                .setScale(2, RoundingMode.HALF_UP);
        BigDecimal ventasTotal = ventasEfectivo.add(ventasQr).add(ventasTarjeta).setScale(2, RoundingMode.HALF_UP);
        BigDecimal balanceNeto = ventasTotal.add(movEntradasTotal).subtract(movSalidasTotal).setScale(2, RoundingMode.HALF_UP);

        Object snapshotObj = dto.getDatosSnapshot();
        if (snapshotObj instanceof Map<?, ?>) {
            @SuppressWarnings("unchecked")
            Map<String, Object> snapshotMap = new LinkedHashMap<>((Map<String, Object>) snapshotObj);
            Map<String, Object> totalesMap = new LinkedHashMap<>();
            if (snapshotMap.get("totalesArqueo") instanceof Map<?, ?>) {
                @SuppressWarnings("unchecked")
                Map<String, Object> existingTotales = (Map<String, Object>) snapshotMap.get("totalesArqueo");
                totalesMap.putAll(existingTotales);
            }
            totalesMap.put("montoInicial", montoInicial);
            totalesMap.put("ventasEfectivo", ventasEfectivo);
            totalesMap.put("ventasTotal", ventasTotal);
            totalesMap.put("movEntradasTotal", movEntradasTotal);
            totalesMap.put("movSalidasTotal", movSalidasTotal);
            totalesMap.put("movEntradasEfectivo", movEntradasEfectivo);
            totalesMap.put("movSalidasEfectivo", movSalidasEfectivo);
            totalesMap.put("efectivoEsperado", efectivoEsperado);
            totalesMap.put("montoFinal", montoFinalExacto);
            totalesMap.put("diferencia", diferencia);
            totalesMap.put("utilidad", balanceNeto);
            totalesMap.put("balanceNeto", balanceNeto);
            snapshotMap.put("totalesArqueo", totalesMap);
            snapshotObj = snapshotMap;
        }

        String entradasJson = toJson(entradasList);
        String salidasJson = toJson(salidasList);
        String snapshotJson = snapshotObj != null ? toJson(snapshotObj) : "{}";

        Integer nuevoReporteId = reporteRepository.registrarArqueo(
                sesionId,
                usuarioId,
                sucursalId,
                montoInicial,
                snapshotJson,
                entradasJson,
                salidasJson,
                dto.getPeriodo() != null ? dto.getPeriodo() : "Turno",
                montoFinalExacto,
                diferencia
        );

        log.info("Arqueo registrado exitosamente -> Reporte ID: {} para el usuarioId: {}, diferencia: {}",
                nuevoReporteId, usuarioId, diferencia);

        if (diferencia.compareTo(BigDecimal.ZERO) != 0) {
            String textoDiferencia = diferencia.compareTo(BigDecimal.ZERO) > 0
                    ? "Sobrante de +Bs. " + diferencia.setScale(2, RoundingMode.HALF_UP)
                    : "Faltante de -Bs. " + diferencia.abs().setScale(2, RoundingMode.HALF_UP);
            notificacionService.emitirParaPropietarioYSupervisor(
                    sucursalId,
                    12,
                    "Diferencia en Arqueo de Caja (R-" + nuevoReporteId + ")",
                    "El arqueo R-" + nuevoReporteId + " registrado por @" + usuarioAutenticado.getUsuario() +
                            " presenta un " + textoDiferencia + " respecto al efectivo esperado en caja (Esperado: Bs. " +
                            efectivoEsperado.setScale(2, RoundingMode.HALF_UP) + ", Declarado: Bs. " +
                            montoFinalExacto.setScale(2, RoundingMode.HALF_UP) + ").",
                    "/caja/libro-mayor"
            );
        }

        return nuevoReporteId;
    }

    /**
     * Lista reportes con filtros y control de acceso por rol.
     */
    public List<ReporteListadoDTO> listarReportes(
            Integer sucursalIdParam,
            String periodo,
            LocalDate fechaDesde,
            LocalDate fechaHasta,
            Integer usuarioIdParam,
            String estadoParam,
            Usuario usuarioAutenticado
    ) {
        Integer sucursalEfectiva = sucursalIdParam;
        Integer usuarioEfectivo = usuarioIdParam;
        String estadoEfectivo = (estadoParam != null && !estadoParam.isBlank()) ? estadoParam.trim().toUpperCase() : "ACTIVOS";

        if (usuarioAutenticado != null) {
            if (usuarioAutenticado.getRolId() == 2) {
                // Supervisor: restringido a su sucursal
                sucursalEfectiva = usuarioAutenticado.getSucursalId();
            } else if (usuarioAutenticado.getRolId() == 1) {
                // Cajero: solo puede ver sus propios reportes activos de su sucursal
                sucursalEfectiva = usuarioAutenticado.getSucursalId();
                usuarioEfectivo = usuarioAutenticado.getUsuarioId();
                estadoEfectivo = "ACTIVOS";
            }
        }

        return reporteRepository.listarReportes(
                sucursalEfectiva,
                periodo,
                fechaDesde,
                fechaHasta,
                usuarioEfectivo,
                estadoEfectivo
        );
    }

    /**
     * Realiza la baja lógica de un reporte (solo Propietario o Supervisor).
     */
    @Transactional
    public void eliminarReporte(Integer reporteId, Usuario usuarioAutenticado) {
        if (usuarioAutenticado == null || usuarioAutenticado.getRolId() == null) {
            throw new SecurityException("Debe iniciar sesión para dar de baja un reporte.");
        }
        int rol = usuarioAutenticado.getRolId();
        if (rol != 2 && rol != 3) {
            throw new SecurityException("Solo un Supervisor o Propietario puede dar de baja un reporte.");
        }

        ReporteDetalleDTO detalle = reporteRepository.obtenerDetalleReporte(reporteId)
                .orElseThrow(() -> new IllegalArgumentException("No se encontró el reporte #" + reporteId + "."));

        if (rol == 2 && !Objects.equals(usuarioAutenticado.getSucursalId(), detalle.getSucursalId())) {
            throw new SecurityException("No tiene permiso para dar de baja reportes de otra sucursal.");
        }

        log.warn("Baja lógica de reporte #{} solicitada por usuarioId={} (rol={})",
                reporteId, usuarioAutenticado.getUsuarioId(), rol);
        reporteRepository.eliminarReporte(reporteId, usuarioAutenticado.getUsuarioId());
    }

    /**
     * Obtiene el detalle de un reporte y valida visibilidad por rol.
     */
    public Optional<ReporteDetalleDTO> obtenerDetalleReporte(Integer reporteId, Usuario usuarioAutenticado) {
        Optional<ReporteDetalleDTO> opt = reporteRepository.obtenerDetalleReporte(reporteId);
        if (opt.isEmpty()) return Optional.empty();

        ReporteDetalleDTO detalle = opt.get();
        if (usuarioAutenticado != null && usuarioAutenticado.getRolId() != null) {
            if (usuarioAutenticado.getRolId() == 2 && !Objects.equals(usuarioAutenticado.getSucursalId(), detalle.getSucursalId())) {
                log.warn("Supervisor intentó consultar reporte de otra sucursal: {}", reporteId);
                return Optional.empty();
            }
            if (usuarioAutenticado.getRolId() == 1 && (!Objects.equals(usuarioAutenticado.getSucursalId(), detalle.getSucursalId())
                    || !Objects.equals(usuarioAutenticado.getUsuarioId(), detalle.getUsuarioCreacion()))) {
                log.warn("Cajero intentó consultar reporte ajeno o de otra sucursal: {}", reporteId);
                return Optional.empty();
            }
        }

        return opt;
    }

    /**
     * Genera un corte financiero consolidado por período (Diario, Semanal, Mensual, etc.)
     */
    @Transactional
    public ReporteDetalleDTO generarReportePeriodo(GenerarReportePeriodoDTO dto, Usuario usuarioAutenticado) {
        if (usuarioAutenticado == null) {
            throw new SecurityException("Debe iniciar sesión para generar un reporte.");
        }

        if (dto.getFechaInicio() == null || dto.getFechaFin() == null) {
            throw new IllegalArgumentException("Debe especificar fecha de inicio y fecha de fin.");
        }

        if (dto.getFechaInicio().isAfter(dto.getFechaFin())) {
            throw new IllegalArgumentException("La fecha de inicio no puede ser posterior a la fecha de fin.");
        }

        Integer sucursalEfectiva = dto.getSucursalId();
        if (usuarioAutenticado.getRolId() == 3) {
            // Propietario: puede elegir cualquier sucursal, o usar la de sesión si no se especifica
            if (sucursalEfectiva == null || sucursalEfectiva <= 0) {
                sucursalEfectiva = usuarioAutenticado.getSucursalId();
            }
        } else {
            // Supervisor o Cajero: restringido estrictamente a su sucursal asignada
            sucursalEfectiva = usuarioAutenticado.getSucursalId();
        }

        if (sucursalEfectiva == null || sucursalEfectiva <= 0) {
            throw new IllegalArgumentException("Debe especificar una sucursal válida para generar el reporte.");
        }

        String periodo = dto.getPeriodo();
        if (periodo == null || periodo.isBlank()) {
            periodo = "Personalizado";
        }

        log.info("Generando reporte de período: sucursal={}, periodo={}, rango=[{} - {}], usuarioId={}",
                sucursalEfectiva, periodo, dto.getFechaInicio(), dto.getFechaFin(), usuarioAutenticado.getUsuarioId());

        Integer nuevoReporteId = reporteRepository.generarReportePeriodo(
                sucursalEfectiva,
                periodo.trim(),
                dto.getFechaInicio(),
                dto.getFechaFin(),
                usuarioAutenticado.getUsuarioId()
        );

        log.info("Reporte de período generado con éxito -> Reporte ID: {}", nuevoReporteId);

        return reporteRepository.obtenerDetalleReporte(nuevoReporteId)
                .orElseThrow(() -> new IllegalStateException("Error al recuperar el reporte recién generado (ID: " + nuevoReporteId + ")"));
    }

    private String toJson(Object obj) {
        try {
            return objectMapper.writeValueAsString(obj);
        } catch (Exception e) {
            log.error("Error serializando objeto a JSON: {}", e.getMessage());
            return "[]";
        }
    }
}
