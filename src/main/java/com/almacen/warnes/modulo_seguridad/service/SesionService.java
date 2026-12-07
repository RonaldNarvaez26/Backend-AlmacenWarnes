package com.almacen.warnes.modulo_seguridad.service;

import com.almacen.warnes.modulo_analitica.dto.ArqueoResumenTurnoDTO;
import com.almacen.warnes.modulo_analitica.repository.ReporteRepository;
import com.almacen.warnes.modulo_seguridad.dto.SesionDTO;
import com.almacen.warnes.modulo_seguridad.dto.SesionListadoDTO;
import com.almacen.warnes.modulo_seguridad.model.Usuario;
import com.almacen.warnes.modulo_seguridad.repository.SesionRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.messaging.simp.SimpMessagingTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionSynchronization;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.Optional;

@Slf4j
@Service
@RequiredArgsConstructor
public class SesionService {

    private final SesionRepository sesionRepository;
    private final ReporteRepository reporteRepository;
    private final SimpMessagingTemplate messagingTemplate;

    @Transactional
    public Integer abrirSesion(Integer usuarioId) {
        log.info("Abriendo o retomando sesión para usuarioId: {}", usuarioId);
        Integer sesionId = sesionRepository.abrirSesion(usuarioId);
        log.info("Sesión activa confirmada -> ID: {} para usuarioId: {}", sesionId, usuarioId);
        return sesionId;
    }

    @Transactional
    public Integer cerrarSesionDirecta(Integer sesionId, Integer usuarioId) {
        log.info("Cerrando sesión directa ID: {} para usuarioId: {}", sesionId, usuarioId);
        Integer duracionMinutos = sesionRepository.cerrarSesion(sesionId, usuarioId);
        log.info("Sesión ID: {} cerrada con éxito. Duración: {} minutos", sesionId, duracionMinutos);
        return duracionMinutos;
    }

    @Transactional
    public Integer cerrarSesionDirecta(Integer sesionId, Usuario usuarioAuth) {
        if (usuarioAuth.getRolId() != null && usuarioAuth.getRolId() == 1) {
            Optional<ArqueoResumenTurnoDTO> resumenOpt = reporteRepository.obtenerResumenTurno(usuarioAuth.getUsuarioId());
            if (resumenOpt.isPresent()) {
                ArqueoResumenTurnoDTO r = resumenOpt.get();
                if (Boolean.TRUE.equals(r.getRequiereArqueo()) || Boolean.TRUE.equals(r.getCajaHabilitada())) {
                    throw new IllegalStateException(
                            "El cajero tiene su caja habilitada o actividad en el turno. Debe realizar el Arqueo de Caja para cerrar el turno, o usar 'Solo Cerrar Sesión' para mantenerlo abierto."
                    );
                }
            }
        }
        return cerrarSesionDirecta(sesionId, usuarioAuth.getUsuarioId());
    }

    @Transactional
    public Integer asignarMontoInicial(Integer sesionId, BigDecimal montoInicial, Usuario autorizador) {
        if (autorizador == null || autorizador.getRolId() == null || (autorizador.getRolId() != 2 && autorizador.getRolId() != 3)) {
            throw new SecurityException("Solo un Supervisor o Propietario puede asignar el monto inicial de caja.");
        }
        if (montoInicial == null || montoInicial.compareTo(BigDecimal.ZERO) < 0) {
            throw new IllegalArgumentException("El monto inicial debe ser mayor o igual a 0.00.");
        }

        Map<String, Object> info = sesionRepository.obtenerInfoSesionParaAutorizacion(sesionId)
                .orElseThrow(() -> new IllegalArgumentException("No se encontró la sesión solicitada (ID: " + sesionId + ")."));

        if (info.get("hora_sesion_cerrada") != null) {
            throw new IllegalStateException("La sesión ya fue cerrada; no se puede asignar un monto inicial.");
        }

        Integer rolCajero = info.get("rol_id") != null ? ((Number) info.get("rol_id")).intValue() : null;
        if (rolCajero == null || rolCajero != 1) {
            throw new IllegalStateException("Solo las sesiones de Cajeros requieren apertura con monto inicial.");
        }

        Integer sucursalCajero = info.get("sucursal_id") != null ? ((Number) info.get("sucursal_id")).intValue() : null;
        if (autorizador.getRolId() == 2 && !Objects.equals(autorizador.getSucursalId(), sucursalCajero)) {
            throw new SecurityException("Un supervisor solo puede habilitar cajas de cajeros de su propia sucursal.");
        }

        log.info("Asignando monto inicial Bs. {} a sesionId={} por usuarioId={} (rol={})",
                montoInicial, sesionId, autorizador.getUsuarioId(), autorizador.getRolId());
        Integer resultado = sesionRepository.asignarMontoInicial(sesionId, montoInicial, autorizador.getUsuarioId());

        Integer usuarioCajeroId = info.get("usuario_id") != null ? ((Number) info.get("usuario_id")).intValue() : null;
        if (usuarioCajeroId != null) {
            notificarAperturaCajaPostCommit(usuarioCajeroId, sesionId, montoInicial, autorizador.getUsuario());
        }
        return resultado;
    }

    private void notificarAperturaCajaPostCommit(Integer usuarioCajeroId, Integer sesionId,
                                                 BigDecimal montoInicial, String autorizadoPor) {
        Runnable enviarEvento = () -> {
            try {
                Map<String, Object> payload = Map.of(
                        "tipoEvento", "MONTO_INICIAL_ASIGNADO",
                        "sesionId", sesionId,
                        "usuarioId", usuarioCajeroId,
                        "montoInicial", montoInicial,
                        "autorizadoPor", autorizadoPor != null ? autorizadoPor : ""
                );
                String destino = "/topic/sesion/" + usuarioCajeroId + "/caja";
                messagingTemplate.convertAndSend(destino, (Object) payload);
                log.info("Evento STOMP {} enviado a {} (montoInicial={})",
                        payload.get("tipoEvento"), destino, montoInicial);
            } catch (Exception e) {
                log.warn("No se pudo enviar notificación WebSocket de apertura de caja para usuarioId={}: {}",
                        usuarioCajeroId, e.getMessage());
            }
        };

        if (TransactionSynchronizationManager.isSynchronizationActive()) {
            TransactionSynchronizationManager.registerSynchronization(new TransactionSynchronization() {
                @Override
                public void afterCommit() {
                    enviarEvento.run();
                }
            });
        } else {
            enviarEvento.run();
        }
    }

    public Optional<SesionDTO> obtenerSesionActiva(Integer usuarioId) {
        return sesionRepository.obtenerSesionActiva(usuarioId);
    }

    public List<SesionListadoDTO> listarSesionesAuditoria(
            Integer usuarioIdFiltro,
            Integer sucursalIdFiltro,
            Boolean soloActivas,
            LocalDate fechaDesde,
            LocalDate fechaHasta,
            String textoBusqueda,
            Usuario usuarioAutenticado
    ) {
        Integer sucursalEfectiva = sucursalIdFiltro;
        // Si el usuario es Supervisor (rol 2), solo puede ver las sesiones de su sucursal
        if (usuarioAutenticado != null && usuarioAutenticado.getRolId() == 2) {
            sucursalEfectiva = usuarioAutenticado.getSucursalId();
        }

        return sesionRepository.listarSesiones(
                usuarioIdFiltro,
                sucursalEfectiva,
                soloActivas,
                fechaDesde,
                fechaHasta,
                textoBusqueda
        );
    }

    @Transactional
    public Integer purgarSesionesAntiguas(Integer mesesRetencion) {
        log.info("Iniciando purga física de sesiones cerradas mayores a {} meses", mesesRetencion);
        Integer eliminadas = sesionRepository.purgarSesionesAntiguas(mesesRetencion);
        log.info("Purga de sesiones finalizada -> {} registros eliminados", eliminadas);
        return eliminadas;
    }
}
