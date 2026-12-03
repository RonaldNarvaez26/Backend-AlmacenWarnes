package com.almacen.warnes.modulo_seguridad.service;

import com.almacen.warnes.modulo_notificaciones.service.NotificacionService;
import com.almacen.warnes.modulo_seguridad.dto.SesionDTO;
import com.almacen.warnes.modulo_seguridad.jwt.BlockedUsersRegistry;
import com.almacen.warnes.modulo_seguridad.model.Usuario;
import com.almacen.warnes.modulo_seguridad.repository.SesionRepository;
import com.almacen.warnes.modulo_seguridad.repository.UsuarioRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.security.authentication.BadCredentialsException;
import org.springframework.security.authentication.LockedException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;

import java.time.Duration;
import java.time.LocalDateTime;
import java.util.Map;
import java.util.Optional;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Servicio dedicado al control de intentos fallidos de inicio de sesión.
 * Usa Propagation.REQUIRES_NEW para persistir el conteo y bloqueo incluso cuando el login lanza excepción.
 */
@Slf4j
@Service
@RequiredArgsConstructor
public class LoginAttemptService {

    private static final int UMBRAL_ADVERTENCIA = 5;
    private static final int MAX_INTENTOS = 10;
    private static final long COOLDOWN_PROPIETARIO_MINUTOS = 10L;

    private final UsuarioRepository usuarioRepository;
    private final BlockedUsersRegistry blockedUsersRegistry;
    private final SesionRepository sesionRepository;
    private final NotificacionService notificacionService;

    private final Map<Integer, LocalDateTime> cooldownPropietarioHasta = new ConcurrentHashMap<>();

    public static class LoginWarningException extends BadCredentialsException {
        private final int intentosRestantes;

        public LoginWarningException(String msg, int intentosRestantes) {
            super(msg);
            this.intentosRestantes = intentosRestantes;
        }

        public int getIntentosRestantes() {
            return intentosRestantes;
        }
    }

    public void verificarCooldownPropietario(Usuario u) {
        if (u.getRolId() == null || u.getRolId() != 3) {
            return;
        }
        LocalDateTime hasta = cooldownPropietarioHasta.get(u.getUsuarioId());
        if (hasta == null) {
            return;
        }
        LocalDateTime ahora = LocalDateTime.now();
        if (ahora.isBefore(hasta)) {
            long segRestantes = Duration.between(ahora, hasta).getSeconds();
            long minRestantes = Math.max(1L, (segRestantes + 59L) / 60L);
            throw new LockedException(
                    "Demasiados intentos fallidos. Por seguridad, espere " + minRestantes +
                    " minuto(s) antes de volver a intentar."
            );
        }
        cooldownPropietarioHasta.remove(u.getUsuarioId());
    }

    @Transactional(
            propagation = Propagation.REQUIRES_NEW,
            noRollbackFor = {BadCredentialsException.class, LockedException.class}
    )
    public RuntimeException registrarFalloPassword(Usuario u) {
        Usuario actual = usuarioRepository.findById(u.getUsuarioId()).orElse(u);
        int intentosPrevios = actual.getIntentosFallidos() != null ? actual.getIntentosFallidos() : 0;
        int nuevosIntentos = intentosPrevios + 1;
        boolean esPropietario = actual.getRolId() != null && actual.getRolId() == 3;
        String nombreCompleto = ((actual.getNombres() != null ? actual.getNombres() : "") + " " +
                (actual.getApellidos() != null ? actual.getApellidos() : "")).trim();

        if (esPropietario) {
            if (nuevosIntentos == UMBRAL_ADVERTENCIA) {
                usuarioRepository.actualizarIntentosFallidos(actual.getUsuarioId(), nuevosIntentos);
                notificacionService.emitirParaRol(
                        3,
                        13,
                        "5 Intentos Fallidos en Cuenta Propietario",
                        "Se detectaron 5 intentos fallidos consecutivos de contraseña en la cuenta propietaria @" + actual.getUsuario() + ".",
                        "/admin/usuarios"
                );
                return new LoginWarningException(
                        "Usuario o contraseña incorrectos. Advertencia: te quedan 5 intentos antes del bloqueo temporal de seguridad.",
                        5
                );
            }

            if (nuevosIntentos >= MAX_INTENTOS) {
                usuarioRepository.actualizarIntentosFallidos(actual.getUsuarioId(), 0);
                cooldownPropietarioHasta.put(actual.getUsuarioId(), LocalDateTime.now().plusMinutes(COOLDOWN_PROPIETARIO_MINUTOS));
                notificacionService.emitirParaRol(
                        3,
                        8,
                        "Bloqueo Temporal por 10 Intentos Fallidos (Propietario)",
                        "La cuenta propietaria @" + actual.getUsuario() + " alcanzó 10 intentos fallidos consecutivos y entró en bloqueo temporal por 10 minutos.",
                        "/admin/usuarios"
                );
                return new LockedException(
                        "Se alcanzaron 10 intentos fallidos. Por seguridad, el acceso para esta cuenta se bloqueó temporalmente durante 10 minutos."
                );
            }

            usuarioRepository.actualizarIntentosFallidos(actual.getUsuarioId(), nuevosIntentos);
            if (nuevosIntentos > UMBRAL_ADVERTENCIA) {
                int restantes = MAX_INTENTOS - nuevosIntentos;
                return new LoginWarningException(
                        "Usuario o contraseña incorrectos. Advertencia: te quedan " + restantes +
                        " intento(s) antes del bloqueo temporal.",
                        restantes
                );
            }
            return new BadCredentialsException("Usuario o contraseña incorrectos");
        }

        // Cajero (1) o Supervisor (2)
        if (nuevosIntentos == UMBRAL_ADVERTENCIA) {
            usuarioRepository.actualizarIntentosFallidos(actual.getUsuarioId(), nuevosIntentos);
            notificacionService.emitirParaRol(
                    3,
                    13,
                    "Alerta: 5 Intentos Fallidos de Contraseña",
                    "El usuario " + nombreCompleto + " (@" + actual.getUsuario() + ") acumuló 5 intentos fallidos consecutivos al iniciar sesión.",
                    "/admin/usuarios"
            );
            return new LoginWarningException(
                    "Contraseña incorrecta. Advertencia: solo te quedan 5 intentos antes de que tu cuenta sea bloqueada.",
                    5
            );
        }

        if (nuevosIntentos >= MAX_INTENTOS) {
            actual.setEstado(3);
            actual.setIntentosFallidos(nuevosIntentos);
            actual.setFechaModificacion(LocalDateTime.now());
            usuarioRepository.saveAndFlush(actual);

            blockedUsersRegistry.markBlocked(actual.getUsuarioId());

            try {
                Optional<SesionDTO> sesionActiva = sesionRepository.obtenerSesionActiva(actual.getUsuarioId());
                if (sesionActiva.isPresent()) {
                    sesionRepository.cerrarSesion(sesionActiva.get().getSesionId(), actual.getUsuarioId());
                }
            } catch (Exception e) {
                log.warn("No se pudo cerrar sesión activa tras bloqueo automático de usuarioId {}: {}", actual.getUsuarioId(), e.getMessage());
            }

            notificacionService.emitirParaRol(
                    3,
                    8,
                    "Cuenta Bloqueada por 10 Intentos Fallidos",
                    "La cuenta de " + nombreCompleto + " (@" + actual.getUsuario() + ") fue bloqueada automáticamente tras fallar su contraseña 10 veces.",
                    "/admin/usuarios"
            );

            return new LockedException(
                    "Tu cuenta ha sido bloqueada tras 10 intentos fallidos de contraseña. Contacta con un administrador o propietario."
            );
        }

        usuarioRepository.actualizarIntentosFallidos(actual.getUsuarioId(), nuevosIntentos);
        if (nuevosIntentos > UMBRAL_ADVERTENCIA) {
            int restantes = MAX_INTENTOS - nuevosIntentos;
            return new LoginWarningException(
                    "Contraseña incorrecta. Advertencia: solo te quedan " + restantes +
                    " intento(s) antes de que tu cuenta sea bloqueada.",
                    restantes
            );
        }
        return new BadCredentialsException("Usuario o contraseña incorrectos");
    }

    @Transactional
    public void resetearIntentos(Integer usuarioId) {
        if (usuarioId == null) return;
        cooldownPropietarioHasta.remove(usuarioId);
        usuarioRepository.actualizarIntentosFallidos(usuarioId, 0);
    }

    public void limpiarCooldownMemoria(Integer usuarioId) {
        if (usuarioId != null) {
            cooldownPropietarioHasta.remove(usuarioId);
        }
    }
}
