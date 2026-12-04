package com.almacen.warnes.modulo_notificaciones.service;

import com.almacen.warnes.modulo_notificaciones.dto.*;
import com.almacen.warnes.modulo_notificaciones.model.Notificacion;
import com.almacen.warnes.modulo_notificaciones.repository.NotificacionProcedureRepository;
import com.almacen.warnes.modulo_notificaciones.repository.NotificacionRepository;
import com.almacen.warnes.modulo_seguridad.model.Usuario;
import com.almacen.warnes.modulo_seguridad.repository.UsuarioRepository;
import com.almacen.warnes.modulo_seguridad.util.SecurityContextHelper;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.LocalDateTime;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;

@Slf4j
@Service
@RequiredArgsConstructor
public class NotificacionService {

    private final NotificacionRepository notificacionRepository;
    private final NotificacionProcedureRepository notificacionProcedureRepository;
    private final SecurityContextHelper securityContextHelper;
    private final UsuarioRepository usuarioRepository;

    /**
     * Obtiene el listado consolidado de notificaciones activas para el usuario en sesión
     * y computa los totales por severidad.
     */
    public NotificacionResponseDTO obtenerNotificaciones(Integer sucursalIdParam, Integer usuarioIdParam, String authHeader) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);

        Integer usuarioId = 1;
        Integer rolId = 3;
        Integer sucursalId = sucursalIdParam;

        if (usuarioOpt.isPresent()) {
            Usuario u = usuarioOpt.get();
            usuarioId = u.getUsuarioId();
            rolId = u.getRolId() != null ? u.getRolId() : 3;

            if (rolId == 1 || rolId == 2) {
                sucursalId = (u.getSucursalId() != null) ? u.getSucursalId() : 1;
            } else if (rolId == 3) {
                sucursalId = (sucursalIdParam != null && sucursalIdParam > 0) ? sucursalIdParam : null;
            }
        }

        log.info("Listando notificaciones para usuarioId: {}, rolId: {}, sucursalId: {}", usuarioId, rolId, sucursalId);
        List<NotificacionItemDTO> notificaciones = notificacionProcedureRepository.listarNotificaciones(usuarioId, rolId, sucursalId);

        List<NotificacionItemDTO> noLeidas = notificaciones.stream()
                .filter(n -> !Boolean.TRUE.equals(n.getLeido()))
                .toList();

        long criticas = noLeidas.stream().filter(n -> "CRITICA".equalsIgnoreCase(n.getSeveridad())).count();
        long altas = noLeidas.stream().filter(n -> "ALTA".equalsIgnoreCase(n.getSeveridad())).count();
        long advertencias = noLeidas.stream().filter(n -> "ADVERTENCIA".equalsIgnoreCase(n.getSeveridad())).count();
        long informativas = noLeidas.stream().filter(n -> "INFORMATIVA".equalsIgnoreCase(n.getSeveridad())).count();

        return NotificacionResponseDTO.builder()
                .notificaciones(notificaciones)
                .totalCriticas(criticas)
                .totalAltas(altas)
                .totalAdvertencias(advertencias)
                .totalInformativas(informativas)
                .totalGeneral(noLeidas.size())
                .build();
    }

    /**
     * Marca una notificación específica como leída en la base de datos.
     * Para alertas dinámicas de Stock (1, 2) y Lotes (9, 10), persiste un registro leído en la tabla Notificaciones.
     */
    @Transactional
    public Map<String, Object> marcarLeido(String idNotificacionStr, Integer usuarioIdParam, String authHeader) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);
        if (usuarioOpt.isEmpty() && usuarioIdParam != null) {
            usuarioOpt = usuarioRepository.findById(usuarioIdParam);
        }

        Integer usuarioId = usuarioOpt.map(Usuario::getUsuarioId).orElse(usuarioIdParam);
        Integer rolId = usuarioOpt.map(u -> u.getRolId() != null ? u.getRolId() : 3).orElse(3);
        Integer sucursalConsulta = (rolId == 3)
                ? null
                : usuarioOpt.map(u -> u.getSucursalId() != null ? u.getSucursalId() : 1).orElse(1);

        Map<String, Object> respuesta = new HashMap<>();

        try {
            Integer idNotificacion = Integer.parseInt(idNotificacionStr);
            boolean resultado = notificacionProcedureRepository.marcarNotificacionLeida(idNotificacion, usuarioId);

            respuesta.put("exito", resultado);
            respuesta.put("idNotificacion", idNotificacion);
            respuesta.put("mensaje", resultado ? "Notificación marcada como leída exitosamente." : "No se encontró la notificación o ya estaba leída.");
            return respuesta;
        } catch (NumberFormatException e) {
            if (usuarioId != null && idNotificacionStr.startsWith("DASH_REQ_")) {
                if (marcarSolicitudDashboardLeida(idNotificacionStr)) {
                    respuesta.put("exito", true);
                    respuesta.put("idNotificacion", idNotificacionStr);
                    respuesta.put("mensaje", "Solicitud de Dashboard marcada como leída.");
                    return respuesta;
                }
            }

            if (usuarioId != null && esAlertaDinamicaPersistible(idNotificacionStr)) {
                List<NotificacionItemDTO> activas = notificacionProcedureRepository.listarNotificaciones(
                        usuarioId, rolId, sucursalConsulta);
                Optional<NotificacionItemDTO> encontrada = activas.stream()
                        .filter(item -> idNotificacionStr.equals(item.getIdNotificacion()))
                        .findFirst();

                if (encontrada.isPresent()) {
                    persistirLecturaDinamica(usuarioId, encontrada.get());
                    log.info("Alerta dinámica de inventario {} persistida como leída en BD para usuarioId {}.",
                            idNotificacionStr, usuarioId);
                    respuesta.put("exito", true);
                    respuesta.put("idNotificacion", idNotificacionStr);
                    respuesta.put("mensaje", "Alerta de inventario marcada como leída y registrada en historial.");
                    return respuesta;
                }
            }

            log.info("Notificación con identificador dinámico {}. Marcada como atendida a nivel de sesión.", idNotificacionStr);
            respuesta.put("exito", true);
            respuesta.put("idNotificacion", idNotificacionStr);
            respuesta.put("mensaje", "Alerta dinámica atendida.");
            return respuesta;
        }
    }

    /**
     * Marca todas las notificaciones pendientes del usuario o su rol como leídas,
     * incluyendo las alertas dinámicas de Stock (1, 2) y Lotes (9, 10).
     */
    @Transactional
    public Map<String, Object> marcarTodasLeidas(Integer usuarioIdParam, String authHeader) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);
        if (usuarioOpt.isEmpty() && usuarioIdParam != null) {
            usuarioOpt = usuarioRepository.findById(usuarioIdParam);
        }

        Integer usuarioId = 1;
        Integer rolId = 3;
        Integer sucursalConsulta = null;

        if (usuarioOpt.isPresent()) {
            Usuario u = usuarioOpt.get();
            usuarioId = u.getUsuarioId();
            rolId = u.getRolId() != null ? u.getRolId() : 3;
            sucursalConsulta = (rolId == 3) ? null : (u.getSucursalId() != null ? u.getSucursalId() : 1);
        } else if (usuarioIdParam != null) {
            usuarioId = usuarioIdParam;
        }

        int afectadasFisicas = notificacionProcedureRepository.marcarTodasNotificacionesLeidas(usuarioId, rolId);
        int afectadasDinamicas = 0;

        List<NotificacionItemDTO> activas = notificacionProcedureRepository.listarNotificaciones(
                usuarioId, rolId, sucursalConsulta);
        for (NotificacionItemDTO item : activas) {
            if (esAlertaDinamicaPersistible(item.getIdNotificacion())) {
                persistirLecturaDinamica(usuarioId, item);
                afectadasDinamicas++;
            } else if (item.getIdNotificacion() != null && item.getIdNotificacion().startsWith("DASH_REQ_")) {
                if (marcarSolicitudDashboardLeida(item.getIdNotificacion())) {
                    afectadasDinamicas++;
                }
            }
        }

        int totalAfectadas = afectadasFisicas + afectadasDinamicas;

        Map<String, Object> respuesta = new HashMap<>();
        respuesta.put("exito", true);
        respuesta.put("totalAfectadas", totalAfectadas);
        respuesta.put("mensaje", "Se han marcado " + totalAfectadas + " notificaciones como leídas.");
        return respuesta;
    }

    private boolean marcarSolicitudDashboardLeida(String idNotificacion) {
        try {
            int supervisorId = Integer.parseInt(idNotificacion.substring("DASH_REQ_".length()));
            Optional<Usuario> supOpt = usuarioRepository.findById(supervisorId);
            if (supOpt.isPresent() && supOpt.get().getUsuario() != null) {
                int actualizadas = notificacionRepository.marcarLeidasPorTipoYUsuarioTexto(5, supOpt.get().getUsuario());
                return actualizadas > 0;
            }
        } catch (Exception e) {
            log.warn("No se pudo marcar como leída la solicitud {}: {}", idNotificacion, e.getMessage());
        }
        return false;
    }

    private boolean esAlertaDinamicaPersistible(String idNotificacion) {
        if (idNotificacion == null) return false;
        return idNotificacion.startsWith("STOCK_")
                || idNotificacion.startsWith("LOTE_VENC_")
                || idNotificacion.startsWith("LOTE_POR_VENCER_")
                || idNotificacion.startsWith("SESION_10H_");
    }

    private void persistirLecturaDinamica(Integer usuarioId, NotificacionItemDTO item) {
        if (usuarioId == null || item == null || item.getTipoNotificacion() == null) return;

        String prefijoRuta = (item.getIdNotificacion() != null && item.getIdNotificacion().startsWith("SESION_10H_"))
                ? "/admin/sesiones?alerta="
                : "/inventario?alerta=";
        String direccionClave = prefijoRuta + item.getIdNotificacion();
        if (direccionClave.length() > 100) {
            direccionClave = direccionClave.substring(0, 100);
        }

        LocalDateTime ahora = LocalDateTime.now();
        Optional<Notificacion> previaOpt = notificacionRepository
                .findFirstByUsuarioDestinoAndTipoNotificacionAndDireccionAndLeidoTrueOrderByFechaLeidoDesc(
                        usuarioId, item.getTipoNotificacion(), direccionClave);

        if (previaOpt.isPresent()) {
            Notificacion previa = previaOpt.get();
            previa.setTituloAlerta(item.getTitulo());
            previa.setMensajeAlerta(item.getMensaje());
            previa.setFechaLeido(ahora);
            previa.setOculto(false);
            notificacionRepository.save(previa);
            return;
        }

        Notificacion registro = Notificacion.builder()
                .usuarioDestino(usuarioId)
                .tipoNotificacion(item.getTipoNotificacion())
                .tituloAlerta(item.getTitulo())
                .mensajeAlerta(item.getMensaje())
                .direccion(direccionClave)
                .leido(true)
                .oculto(false)
                .fechaEmision(item.getFechaEvento() != null ? item.getFechaEvento() : ahora)
                .fechaLeido(ahora)
                .build();
        notificacionRepository.save(registro);
    }

    /**
     * Elimina permanentemente una notificación ya leída (ocultando las dinámicas de inventario para que no reaparezcan).
     */
    @Transactional
    public Map<String, Object> eliminarNotificacion(String idNotificacionStr, Integer usuarioIdParam, String authHeader) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);
        if (usuarioOpt.isEmpty() && usuarioIdParam != null) {
            usuarioOpt = usuarioRepository.findById(usuarioIdParam);
        }
        Integer usuarioId = usuarioOpt.map(Usuario::getUsuarioId).orElse(usuarioIdParam);
        Integer rolId = usuarioOpt.map(u -> u.getRolId() != null ? u.getRolId() : 3).orElse(3);

        Integer idNotificacion;
        try {
            idNotificacion = Integer.parseInt(idNotificacionStr);
        } catch (NumberFormatException e) {
            throw new IllegalArgumentException("Solo se pueden eliminar notificaciones registradas y marcadas como leídas.");
        }

        Notificacion n = notificacionRepository.findById(idNotificacion)
                .orElseThrow(() -> new IllegalArgumentException("La notificación ya no existe o fue eliminada."));

        boolean autorizado = (n.getUsuarioDestino() != null && n.getUsuarioDestino().equals(usuarioId))
                || (n.getUsuarioDestino() == null && (n.getRolDestino() == null || n.getRolDestino().equals(rolId)));
        if (!autorizado) {
            throw new IllegalArgumentException("No tienes permisos para eliminar esta notificación.");
        }
        if (!Boolean.TRUE.equals(n.getLeido())) {
            throw new IllegalArgumentException("Primero marca la notificación como leída antes de eliminarla.");
        }

        if (n.getDireccion() != null && (n.getDireccion().startsWith("/inventario?alerta=")
                || n.getDireccion().startsWith("/admin/sesiones?alerta="))) {
            n.setOculto(true);
            notificacionRepository.save(n);
        } else {
            notificacionRepository.delete(n);
        }

        Map<String, Object> respuesta = new HashMap<>();
        respuesta.put("exito", true);
        respuesta.put("idNotificacion", idNotificacion);
        respuesta.put("mensaje", "Notificación eliminada permanentemente.");
        return respuesta;
    }

    /**
     * Elimina permanentemente todas las notificaciones ya leídas visibles para el usuario.
     */
    @Transactional
    public Map<String, Object> eliminarTodasLeidas(Integer usuarioIdParam, String authHeader) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);
        if (usuarioOpt.isEmpty() && usuarioIdParam != null) {
            usuarioOpt = usuarioRepository.findById(usuarioIdParam);
        }
        Integer usuarioId = usuarioOpt.map(Usuario::getUsuarioId).orElse(usuarioIdParam != null ? usuarioIdParam : 1);
        Integer rolId = usuarioOpt.map(u -> u.getRolId() != null ? u.getRolId() : 3).orElse(3);

        int ocultadas = notificacionRepository.ocultarLeidasInventario(usuarioId, rolId);
        int eliminadas = notificacionRepository.eliminarFisicamenteLeidas(usuarioId, rolId);
        int total = ocultadas + eliminadas;

        Map<String, Object> respuesta = new HashMap<>();
        respuesta.put("exito", true);
        respuesta.put("totalEliminadas", total);
        respuesta.put("mensaje", "Se eliminaron permanentemente " + total + " notificaciones leídas.");
        return respuesta;
    }

    /**
     * Registra una nueva notificación física en la tabla Notificaciones
     */
    @Transactional
    public Notificacion crearNotificacion(CrearNotificacionRequestDTO request, Integer usuarioIdParam, String authHeader) {
        Notificacion entidad = Notificacion.builder()
                .usuarioDestino(request.getUsuarioDestino())
                .rolDestino(request.getRolDestino())
                .tipoNotificacion(request.getTipoNotificacion())
                .tituloAlerta(request.getTituloAlerta())
                .mensajeAlerta(request.getMensajeAlerta())
                .direccion(request.getDireccion())
                .leido(false)
                .fechaEmision(LocalDateTime.now())
                .build();

        return notificacionRepository.save(entidad);
    }

    /**
     * Emite una notificación dirigida a un rol específico sin abortar la transacción principal si fallara.
     */
    @Transactional
    public void emitirParaRol(
            Integer rolDestino,
            Integer tipoNotificacion,
            String titulo,
            String mensaje,
            String direccion
    ) {
        try {
            Notificacion entidad = Notificacion.builder()
                    .rolDestino(rolDestino)
                    .tipoNotificacion(tipoNotificacion)
                    .tituloAlerta(titulo)
                    .mensajeAlerta(mensaje)
                    .direccion(direccion)
                    .leido(false)
                    .fechaEmision(LocalDateTime.now())
                    .build();
            notificacionRepository.save(entidad);
        } catch (Exception e) {
            log.warn("No se pudo registrar notificación tipo {} para rol {}: {}", tipoNotificacion, rolDestino, e.getMessage());
        }
    }

    /**
     * Emite una notificación separada para Propietario (rol 3) y a los Supervisores activos de la sucursal mediante usuario_destino.
     */
    @Transactional
    public void emitirParaPropietarioYSupervisor(
            Integer sucursalId,
            Integer tipoNotificacion,
            String titulo,
            String mensaje,
            String direccion
    ) {
        String mensajePropietario = mensaje;
        if (sucursalId != null && sucursalId > 0) {
            try {
                String codigoSuc = notificacionProcedureRepository.obtenerCodigoSucursal(sucursalId);
                if (codigoSuc != null && !codigoSuc.isBlank()) {
                    mensajePropietario = "[" + codigoSuc + "] " + mensaje;
                }
            } catch (Exception ignored) {
            }
        }
        emitirParaRol(3, tipoNotificacion, titulo, mensajePropietario, direccion);
        if (sucursalId == null) {
            return;
        }
        try {
            List<Usuario> supervisores = usuarioRepository.findSupervisoresActivosPorSucursal(sucursalId);
            for (Usuario sup : supervisores) {
                emitirParaUsuario(sup.getUsuarioId(), tipoNotificacion, titulo, mensaje, direccion);
            }
        } catch (Exception e) {
            log.warn("No se pudo notificar a supervisores de la sucursal {}: {}", sucursalId, e.getMessage());
        }
    }

    /**
     * Emite una notificación dirigida a un usuario específico.
     */
    @Transactional
    public void emitirParaUsuario(
            Integer usuarioDestino,
            Integer tipoNotificacion,
            String titulo,
            String mensaje,
            String direccion
    ) {
        if (usuarioDestino == null) return;
        try {
            Notificacion entidad = Notificacion.builder()
                    .usuarioDestino(usuarioDestino)
                    .tipoNotificacion(tipoNotificacion)
                    .tituloAlerta(titulo)
                    .mensajeAlerta(mensaje)
                    .direccion(direccion)
                    .leido(false)
                    .fechaEmision(LocalDateTime.now())
                    .build();
            notificacionRepository.save(entidad);
        } catch (Exception e) {
            log.warn("No se pudo registrar notificación tipo {} para usuario {}: {}", tipoNotificacion, usuarioDestino, e.getMessage());
        }
    }

    /**
     * Marca como leídas las solicitudes de recuperación de contraseña (tipo 7) ya atendidas para un usuario.
     */
    @Transactional
    public void resolverAlertasRecuperacionPassword(String username) {
        if (username == null || username.isBlank()) return;
        try {
            notificacionRepository.marcarLeidasPorTipoYUsuarioTexto(7, username.trim());
        } catch (Exception e) {
            log.warn("No se pudieron cerrar alertas de recuperación para @{}: {}", username, e.getMessage());
        }
    }

    /**
     * Verifica en tiempo real la disponibilidad de stock previo a una venta
     */
    public VerificacionStockVentaDTO verificarStockVenta(
            Integer sucursalIdParam,
            Integer productoId,
            BigDecimal cantidadSolicitada,
            Integer usuarioIdParam,
            String authHeader
    ) {
        Integer sucursalEfectiva = securityContextHelper.resolverSucursalFiltro(sucursalIdParam, usuarioIdParam, authHeader);
        if (sucursalEfectiva == null) {
            sucursalEfectiva = 1;
        }

        return notificacionProcedureRepository.verificarStockVenta(sucursalEfectiva, productoId, cantidadSolicitada);
    }

    /**
     * Permite a un Supervisor solicitar acceso al Dashboard
     */
    public DashboardPermisoDTO solicitarAccesoDashboard(Integer usuarioIdParam, String authHeader) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);
        if (usuarioOpt.isEmpty()) {
            return DashboardPermisoDTO.builder()
                    .supervisorId(usuarioIdParam)
                    .tieneAcceso(false)
                    .estado("ERROR")
                    .mensaje("No se pudo identificar la sesión del usuario.")
                    .build();
        }

        Usuario usuario = usuarioOpt.get();
        if (usuario.getRolId() == null || usuario.getRolId() != 2) {
            return DashboardPermisoDTO.builder()
                    .supervisorId(usuario.getUsuarioId())
                    .tieneAcceso(usuario.getRolId() != null && usuario.getRolId() == 3)
                    .estado("DENEGADO")
                    .mensaje("Solo los usuarios con rol Supervisor pueden solicitar acceso al Dashboard.")
                    .build();
        }

        Map<String, String> resultadoSp = notificacionProcedureRepository.solicitarDashboard(usuario.getUsuarioId());
        String estadoSp = resultadoSp.get("estado");
        String mensajeSp = resultadoSp.get("mensaje");

        String estadoActual = notificacionProcedureRepository.obtenerEstadoDashboardSupervisor(usuario.getUsuarioId());
        boolean tieneAcceso = "APROBADO".equalsIgnoreCase(estadoActual);

        return DashboardPermisoDTO.builder()
                .supervisorId(usuario.getUsuarioId())
                .tieneAcceso(tieneAcceso)
                .estado(estadoActual)
                .mensaje(mensajeSp != null ? mensajeSp : estadoSp)
                .build();
    }

    /**
     * Permite al Propietario aprobar o rechazar una solicitud de acceso al Dashboard
     */
    public DashboardPermisoDTO resolverAccesoDashboard(
            Integer supervisorId,
            Boolean autorizar,
            Integer usuarioIdParam,
            String authHeader
    ) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);
        if (usuarioOpt.isEmpty()) {
            return DashboardPermisoDTO.builder()
                    .supervisorId(supervisorId)
                    .tieneAcceso(false)
                    .estado("ERROR")
                    .mensaje("No se pudo identificar la sesión del usuario Propietario.")
                    .build();
        }

        Usuario propietario = usuarioOpt.get();
        if (propietario.getRolId() == null || propietario.getRolId() != 3) {
            return DashboardPermisoDTO.builder()
                    .supervisorId(supervisorId)
                    .tieneAcceso(false)
                    .estado("ERROR")
                    .mensaje("Acceso denegado: Solo el Propietario puede autorizar o revocar accesos al Dashboard.")
                    .build();
        }

        Map<String, String> resultadoSp = notificacionProcedureRepository.resolverDashboard(
                supervisorId,
                autorizar,
                propietario.getUsuarioId()
        );

        String estadoSp = resultadoSp.get("estado");
        String mensajeSp = resultadoSp.get("mensaje");

        String estadoActual = notificacionProcedureRepository.obtenerEstadoDashboardSupervisor(supervisorId);
        boolean tieneAcceso = "APROBADO".equalsIgnoreCase(estadoActual);

        return DashboardPermisoDTO.builder()
                .supervisorId(supervisorId)
                .tieneAcceso(tieneAcceso)
                .estado(estadoActual)
                .mensaje(mensajeSp != null ? mensajeSp : estadoSp)
                .build();
    }

    /**
     * Consulta el estado de permiso de Dashboard para un usuario o supervisor
     */
    public DashboardPermisoDTO consultarEstadoDashboard(
            Integer supervisorIdParam,
            Integer usuarioIdParam,
            String authHeader
    ) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);

        Integer targetUserId = supervisorIdParam;
        if (targetUserId == null && usuarioOpt.isPresent()) {
            targetUserId = usuarioOpt.get().getUsuarioId();
        }

        if (usuarioOpt.isPresent()) {
            Usuario u = usuarioOpt.get();
            // Propietario siempre tiene acceso irrestricto al Dashboard
            if (u.getRolId() != null && u.getRolId() == 3) {
                if (supervisorIdParam == null || supervisorIdParam.equals(u.getUsuarioId())) {
                    return DashboardPermisoDTO.builder()
                            .supervisorId(u.getUsuarioId())
                            .tieneAcceso(true)
                            .estado("APROBADO")
                            .mensaje("Acceso irrestricto de Propietario.")
                            .build();
                }
            } else if (u.getRolId() != null && u.getRolId() == 1) {
                // Cajero denegado
                return DashboardPermisoDTO.builder()
                        .supervisorId(u.getUsuarioId())
                        .tieneAcceso(false)
                        .estado("DENEGADO")
                        .mensaje("Los usuarios con rol Cajero no cuentan con acceso al Dashboard.")
                        .build();
            }
        }

        if (targetUserId == null) {
            return DashboardPermisoDTO.builder()
                    .supervisorId(null)
                    .tieneAcceso(false)
                    .estado("NINGUNO")
                    .mensaje("No se ha especificado el usuario supervisor.")
                    .build();
        }

        String estadoActual = notificacionProcedureRepository.obtenerEstadoDashboardSupervisor(targetUserId);
        boolean tieneAcceso = "APROBADO".equalsIgnoreCase(estadoActual);

        String mensaje;
        switch (estadoActual) {
            case "APROBADO":
                mensaje = "Acceso concedido al Dashboard.";
                break;
            case "PENDIENTE":
                mensaje = "Solicitud pendiente de aprobación por el Propietario.";
                break;
            case "RECHAZADO":
                mensaje = "La solicitud de acceso al Dashboard fue rechazada por el Propietario.";
                break;
            default:
                mensaje = "No existe ninguna solicitud de acceso registrada.";
                break;
        }

        return DashboardPermisoDTO.builder()
                .supervisorId(targetUserId)
                .tieneAcceso(tieneAcceso)
                .estado(estadoActual)
                .mensaje(mensaje)
                .build();
    }

    private Integer validarPropietarioConfig(Integer usuarioIdParam, String authHeader) {
        Optional<Usuario> usuarioOpt = securityContextHelper.obtenerUsuarioSesion(usuarioIdParam, authHeader);
        if (usuarioOpt.isEmpty() && usuarioIdParam != null) {
            usuarioOpt = usuarioRepository.findById(usuarioIdParam);
        }
        if (usuarioOpt.isPresent()) {
            Usuario u = usuarioOpt.get();
            if (u.getRolId() == null || u.getRolId() != 3) {
                throw new SecurityException("Solo el Propietario puede modificar los parámetros de vencimiento.");
            }
            return u.getUsuarioId();
        }
        return usuarioIdParam != null ? usuarioIdParam : 1;
    }

    /**
     * Consulta la configuración actual de días de anticipación de vencimiento por categoría de producto
     */
    public List<ConfigVencimientoCategoriaDTO> listarConfiguracionVencimiento() {
        return notificacionProcedureRepository.listarConfiguracionVencimiento();
    }

    /**
     * Actualiza globalmente los días de anticipación para todas las categorías
     */
    @Transactional
    public Map<String, Object> actualizarVencimientoGlobal(int diasAnticipacion, Integer usuarioIdParam, String authHeader) {
        Integer usuarioId = validarPropietarioConfig(usuarioIdParam, authHeader);

        log.info("Actualizando vencimiento global a {} días por usuarioId: {}", diasAnticipacion, usuarioId);
        return notificacionProcedureRepository.actualizarVencimientoGlobal(diasAnticipacion, usuarioId);
    }

    /**
     * Actualiza individualmente los días de anticipación para una o múltiples categorías seleccionadas
     */
    @Transactional
    public Map<String, Object> actualizarVencimientoIndividual(
            ActualizarVencimientoIndividualRequestDTO request,
            Integer usuarioIdParam,
            String authHeader
    ) {
        Integer usuarioId = validarPropietarioConfig(usuarioIdParam, authHeader);

        Map<String, Object> respuesta = new HashMap<>();

        if (request.getCategorias() != null && !request.getCategorias().isEmpty()) {
            int actualizadas = 0;
            for (ItemCategoriaDiasDTO item : request.getCategorias()) {
                if (item.getCategoriaId() != null && item.getDiasAnticipacion() != null) {
                    notificacionProcedureRepository.actualizarVencimientoIndividual(
                            item.getCategoriaId(), item.getDiasAnticipacion(), usuarioId);
                    actualizadas++;
                }
            }
            respuesta.put("exito", true);
            respuesta.put("afectados", actualizadas);
            respuesta.put("mensaje", "Se actualizaron satisfactoriamente " + actualizadas + " categorías.");
            return respuesta;
        }

        if (request.getCategoriaId() != null && request.getDiasAnticipacion() != null) {
            Map<String, Object> res = notificacionProcedureRepository.actualizarVencimientoIndividual(
                    request.getCategoriaId(), request.getDiasAnticipacion(), usuarioId);
            respuesta.putAll(res);
            respuesta.put("exito", Boolean.TRUE.equals(res.get("resultado")));
            return respuesta;
        }

        throw new IllegalArgumentException("Debe proporcionar al menos 'categoriaId' y 'diasAnticipacion' o una lista de 'categorias'.");
    }
}
