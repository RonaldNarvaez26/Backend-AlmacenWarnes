package com.almacen.warnes.modulo_seguridad.dto;

import jakarta.validation.constraints.DecimalMin;
import jakarta.validation.constraints.NotNull;
import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

import java.math.BigDecimal;

@Data
@NoArgsConstructor
@AllArgsConstructor
@Builder
public class AsignarMontoInicialDTO {

    @NotNull(message = "El monto inicial es obligatorio.")
    @DecimalMin(value = "0.00", message = "El monto inicial debe ser mayor o igual a 0.00.")
    private BigDecimal montoInicial;
}
