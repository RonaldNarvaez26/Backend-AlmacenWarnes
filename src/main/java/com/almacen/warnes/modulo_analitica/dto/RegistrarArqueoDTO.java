package com.almacen.warnes.modulo_analitica.dto;

import jakarta.validation.Valid;
import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.NotNull;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.math.BigDecimal;
import java.util.ArrayList;
import java.util.List;

@Data
@NoArgsConstructor
@AllArgsConstructor
@Builder
public class RegistrarArqueoDTO {

    /**
     * ID de la sesión. Si es nulo, el backend busca la sesión activa del usuario.
     */
    private Integer sesionId;

    /**
     * Monto inicial de caja asignado en la sesión (opcional en payload; se prioriza el de la sesión).
     */
    private BigDecimal montoBase;

    /**
     * Efectivo físico contado y declarado en caja al cierre del turno.
     */
    @NotNull(message = "El monto final en efectivo es obligatorio.")
    @DecimalMin(value = "0.00", message = "El monto final en efectivo debe ser mayor o igual a 0.00.")
    private BigDecimal montoFinal;

    /**
     * Indicadores congelados del turno (ventas esperadas, declaradas, diferencias, top productos).
     */
    private Object datosSnapshot;

    @Valid
    @Builder.Default
    private List<PartidaArqueoDTO> entradas = new ArrayList<>();

    @Valid
    @Builder.Default
    private List<PartidaArqueoDTO> salidas = new ArrayList<>();

    @Builder.Default
    private String periodo = "Turno";
}
