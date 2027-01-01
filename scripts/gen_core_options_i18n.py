#!/usr/bin/env python3
"""Generates src/core/core_options_i18n.gd from tests/fixtures/core_options_en.json
and the es_MX translation tables below.

Run: python scripts/gen_core_options_i18n.py
Fails when any non-empty English label/info (or any non-palette value) in the
fixture has no es_MX translation.
"""
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FIXTURE = os.path.join(ROOT, "tests", "fixtures", "core_options_en.json")
TARGET = os.path.join(ROOT, "src", "core", "core_options_i18n.gd")

# Category labels by category_key (category_label is "System", "Video"...).
CATEGORIES_ES = {
    "system": "Sistema",
    "video": "Video",
    "audio": "Audio",
    "input": "Entrada",
    "performance": "Rendimiento",
    "hacks": "Trucos de emulación",
    "lightgun": "Pistola de luz",
    "advanced_av": "Audio/video avanzado",
    "core": "General",
}

# Shared value labels (English label -> es_MX).
VALUES_ES_COMMON = {
    "disabled": "desactivado",
    "enabled": "activado",
    "Auto": "Automático",
    "4:3": "4:3",
    "Autodetect": "Autodetectar",
    "Internal": "Interna",
    "Custom": "Personalizada",
    "GBC Only": "Solo GBC",
    "Always": "Siempre",
    "Accurate": "Preciso",
    "Smart": "Inteligente",
    "Use device sensor if available": "Usar sensor del dispositivo si existe",
    "Auto (Threshold)": "Automático (umbral)",
    "Fixed Interval": "Intervalo fijo",
    "NTSC": "NTSC",
    "PAL": "PAL",
    "Famicom": "Famicom",
    "Dendy": "Dendy",
    "SAV + UPS (Default)": "SAV + UPS (predeterminado)",
    "UPS (Standalone Nestopia)": "UPS (Nestopia independiente)",
    "IPS (Mesen)": "IPS (Mesen)",
    "Raw": "Sin procesar",
    "4:3 (DAR)": "4:3 (DAR)",
    "5:4 (DAR)": "5:4 (DAR)",
    "Combined range of both controllers (32-166)": "Rango combinado de ambos controles (32-166)",
    "Arkanoid I controller range (46-166)": "Rango del control Arkanoid I (46-166)",
    "Arkanoid II controller range (32-153)": "Rango del control Arkanoid II (32-153)",
    "4:3 (Preserved)": "4:3 (conservado)",
    "~8 Pixels": "~8 píxeles",
    "12 Pixels": "12 píxeles",
    "16 Pixels": "16 píxeles",
    "Auto (~8 Pixels)": "Automático (~8 píxeles)",
    "2x (H+V)": "2x (H+V)",
    "4x (H+V)": "4x (H+V)",
    "Compatibility (snes9x2010)": "Compatibilidad (snes9x2010)",
    "Hardware-derived": "Derivado del hardware",
    "Light": "Ligero",
    "Compatible": "Compatible",
    "Max": "Máximo",
    "Fast": "Rápido",
    "Central": "Central",
    "Above Screen": "Arriba de la pantalla",
    "Below Screen": "Abajo de la pantalla",
    "Simple": "Simple",
    "LCD Ghosting (Accurate)": "Estela LCD (precisa)",
    "LCD Ghosting (Fast)": "Estela LCD (rápida)",
    "Sinc": "Sinc",
    "Cosine": "Coseno",
    "Monochrome": "Monocromo",
    "Composite Video": "Video compuesto",
    "Composite": "Compuesto",
    "S-Video": "S-Video",
    "RF": "RF",
    "RGB": "RGB",
    "RGB SCART": "RGB SCART",
    "Uncorrected": "Sin corregir",
    "Random": "Aleatorio",
    "Mouse": "Ratón",
    "Pointer": "Puntero",
    "Light gun": "Pistola de luz",
    "Light Gun": "Pistola de luz",
    "Touchscreen": "Pantalla táctil",
    "Gaussian": "Gaussiana",
    "Cubic": "Cúbica",
    "Linear": "Lineal",
    "None": "Ninguna",
    "Merge": "Fusionar",
    "Blur": "Desenfoque",
    "Stable": "Estable",
    "Smooth": "Suave",
    "Bottom": "Inferior",
    "Top": "Superior",
    "White": "Blanco",
    "White (blend)": "Blanco (mezcla)",
    "Red": "Rojo",
    "Red (blend)": "Rojo (mezcla)",
    "Orange": "Naranja",
    "Orange (blend)": "Naranja (mezcla)",
    "Yellow": "Amarillo",
    "Yellow (blend)": "Amarillo (mezcla)",
    "Green": "Verde",
    "Green (blend)": "Verde (mezcla)",
    "Cyan": "Cian",
    "Cyan (blend)": "Cian (mezcla)",
    "Sky": "Celeste",
    "Sky (blend)": "Celeste (mezcla)",
    "Blue": "Azul",
    "Blue (blend)": "Azul (mezcla)",
    "Violet": "Violeta",
    "Violet (blend)": "Violeta (mezcla)",
    "Pink": "Rosa",
    "Pink (blend)": "Rosa (mezcla)",
    "Purple": "Púrpura",
    "Purple (blend)": "Púrpura (mezcla)",
    "Black": "Negro",
    "Black (blend)": "Negro (mezcla)",
    "25% Grey": "Gris 25%",
    "25% Grey (blend)": "Gris 25% (mezcla)",
    "50% Grey": "Gris 50%",
    "50% Grey (blend)": "Gris 50% (mezcla)",
    "75% Grey": "Gris 75%",
    "75% Grey (blend)": "Gris 75% (mezcla)",
}

VALUES_ES_BY_CORE = {
    "gambatte": {
        "Special 1": "Especial 1",
        "Special 2": "Especial 2",
        "Special 3": "Especial 3",
        "Special 4 (TI-83 Legacy)": "Especial 4 (TI-83 heredada)",
        "TWB64 - Pack 1": "TWB64 - Paquete 1",
        "TWB64 - Pack 2": "TWB64 - Paquete 2",
        "TWB64 - Pack 3": "TWB64 - Paquete 3",
        "PixelShift - Pack 1": "PixelShift - Paquete 1",
        "Above Screen": "Arriba de la pantalla",
        "Below Screen": "Abajo de la pantalla",
        "GB - DMG": "GB - DMG",
    },
    "mgba": {
        "Super Game Boy": "Super Game Boy",
        "Super Game Boy Color": "Super Game Boy Color",
        "Grayscale": "Escala de grises",
        "DMG Green": "Verde DMG",
        "GB Pocket": "GB Pocket",
        "GB Light": "GB Light",
        "Default Game Boy preset": "Preajuste Game Boy",
        "Game Boy Color presets only": "Solo preajustes Game Boy Color",
        "Super Game Boy presets only": "Solo preajustes Super Game Boy",
        "Any available presets": "Cualquier preajuste disponible",
        "Smart": "Inteligente",
        "Use device sensor if available": "Usar sensor del dispositivo si existe",
        "Remove Known": "Quitar conocidos",
        "Detect and Remove": "Detectar y quitar",
        "Don't Remove": "No quitar",
        "Auto (Threshold)": "Automático (umbral)",
        "Fixed Interval": "Intervalo fijo",
    },
    "nestopia": {
        "SAV + UPS (Default)": "SAV + UPS (predeterminado)",
        "UPS (Standalone Nestopia)": "UPS (Nestopia independiente)",
        "Composite Video": "Video compuesto",
        "Raw": "Sin procesar",
        "4:3 (DAR)": "4:3 (DAR)",
        "5:4 (DAR)": "5:4 (DAR)",
        "Combined range of both controllers (32-166)": "Rango combinado de ambos controles (32-166)",
        "Arkanoid I controller range (46-166)": "Rango del control Arkanoid I (46-166)",
        "Arkanoid II controller range (32-153)": "Rango del control Arkanoid II (32-153)",
    },
    "snes9x": {
        "4:3": "4:3",
        "4:3 (Preserved)": "4:3 (conservado)",
        "~8 Pixels": "~8 píxeles",
        "12 Pixels": "12 píxeles",
        "16 Pixels": "16 píxeles",
        "Auto (~8 Pixels)": "Automático (~8 píxeles)",
        "2x": "2x",
        "4x": "4x",
        "2x (H+V)": "2x (H+V)",
        "4x (H+V)": "4x (H+V)",
        "Stable": "Estable",
        "Smooth": "Suave",
        "Merge": "Fusionar",
        "Blur": "Desenfoque",
        "Composite": "Compuesto",
        "Gaussian": "Gaussiana",
        "Cubic": "Cúbica",
        "None": "Ninguna",
        "Linear": "Lineal",
        "Compatibility (snes9x2010)": "Compatibilidad (snes9x2010)",
        "Hardware-derived": "Derivado del hardware",
        "Light": "Ligero",
        "Compatible": "Compatible",
        "Max": "Máximo",
        "Touchscreen": "Pantalla táctil",
    },
}

LABELS_ES = {
    "gambatte": {
        "gambatte_gb_colorization": "Colorización GB",
        "gambatte_gb_internal_palette": "Paleta interna",
        "gambatte_gb_palette_twb64_1": "> Paleta TWB64 - Paquete 1",
        "gambatte_gb_palette_twb64_2": "> Paleta TWB64 - Paquete 2",
        "gambatte_gb_palette_twb64_3": "> Paleta TWB64 - Paquete 3",
        "gambatte_gb_palette_pixelshift_1": "> Paleta PixelShift - Paquete 1",
        "gambatte_gbc_color_correction": "Corrección de color",
        "gambatte_gbc_color_correction_mode": "Modo de corrección de color",
        "gambatte_gbc_frontlight_position": "Corrección de color - Posición de luz",
        "gambatte_dark_filter_level": "Filtro oscuro (%)",
        "gambatte_mix_frames": "Mezcla entre fotogramas",
        "gambatte_audio_resampler": "Remuestreo de audio",
        "gambatte_gb_hwmode": "Hardware emulado (requiere reinicio)",
        "gambatte_gb_bootloader": "Arranque oficial (requiere reinicio)",
        "gambatte_up_down_allowed": "Permitir direcciones opuestas",
        "gambatte_turbo_period": "Intervalo del turbo",
        "gambatte_rumble_level": "Fuerza de vibración",
    },
    "mgba": {
        "mgba_gb_model": "Modelo de Game Boy (reinicio)",
        "mgba_use_bios": "Usar BIOS si existe (reinicio)",
        "mgba_skip_bios": "Saltar la intro del BIOS (reinicio)",
        "mgba_gb_colors": "Paleta predeterminada de Game Boy",
        "mgba_gb_colors_preset": "Paletas de hardware Game Boy (reinicio)",
        "mgba_sgb_borders": "Bordes de Super Game Boy (reinicio)",
        "mgba_color_correction": "Corrección de color",
        "mgba_interframe_blending": "Mezcla entre fotogramas",
        "mgba_audio_low_pass_filter": "Filtro pasa-bajos",
        "mgba_audio_low_pass_range": "Nivel del filtro",
        "mgba_allow_opposing_directions": "Permitir direcciones opuestas",
        "mgba_solar_sensor_level": "Nivel del sensor solar",
        "mgba_force_gbp": "Vibración Game Boy Player (reinicio)",
        "mgba_idle_optimization": "Eliminar bucles de espera",
        "mgba_frameskip": "Salto de fotogramas",
        "mgba_frameskip_threshold": "Umbral de salto (%)",
        "mgba_frameskip_interval": "Intervalo de salto",
    },
    "nestopia": {
        "nestopia_favored_system": "Sistema preferido",
        "nestopia_force_system": "Forzar sistema",
        "nestopia_fds_auto_insert": "Inserción automática de FDS",
        "nestopia_fds_savefile_format": "Formato de guardado FDS",
        "nestopia_blargg_ntsc_filter": "Filtro NTSC Blargg",
        "nestopia_palette": "Paleta",
        "nestopia_overscan_v_top": "Recortar sobreexploración (arriba)",
        "nestopia_overscan_v_bottom": "Recortar sobreexploración (abajo)",
        "nestopia_overscan_h_left": "Recortar sobreexploración (izquierda)",
        "nestopia_overscan_h_right": "Recortar sobreexploración (derecha)",
        "nestopia_aspect": "Relación de aspecto preferida",
        "nestopia_audio_filter": "Filtro de salida de audio",
        "nestopia_show_advanced_av_settings": "Mostrar ajustes de audio avanzados",
        "nestopia_audio_vol_sq1": "Volumen del canal Cuadrada 1 (%)",
        "nestopia_audio_vol_sq2": "Volumen del canal Cuadrada 2 (%)",
        "nestopia_audio_vol_tri": "Volumen del canal Triangular (%)",
        "nestopia_audio_vol_noise": "Volumen del canal Ruido (%)",
        "nestopia_audio_vol_dpcm": "Volumen del canal DPCM (%)",
        "nestopia_audio_vol_fds": "Volumen del canal FDS (%)",
        "nestopia_audio_vol_mmc5": "Volumen del canal MMC5 (%)",
        "nestopia_audio_vol_vrc6": "Volumen del canal VRC6 (%)",
        "nestopia_audio_vol_vrc7": "Volumen del canal VRC7 (%)",
        "nestopia_audio_vol_n163": "Volumen del canal N163 (%)",
        "nestopia_audio_vol_s5b": "Volumen del canal S5B (%)",
        "nestopia_select_adapter": "Adaptador de 4 jugadores",
        "nestopia_button_shift": "Rotar botones en sentido horario",
        "nestopia_arkanoid_device": "Dispositivo para Arkanoid",
        "nestopia_arkanoid_paddle_range": "Rango de la paleta de Arkanoid",
        "nestopia_zapper_device": "Dispositivo para Zapper",
        "nestopia_show_crosshair": "Mostrar mira",
        "nestopia_turbo_pulse": "Velocidad del pulso turbo",
        "nestopia_nospritelimit": "Quitar límite de sprites",
        "nestopia_dmc_pop_reducer": "Reductor de chasquidos DMC",
        "nestopia_genie_distortion": "Distorsión del Game Genie",
        "nestopia_ram_power_state": "Estado inicial de la RAM",
    },
    "snes9x": {
        "snes9x_region": "Región de la consola (recargar núcleo)",
        "snes9x_aspect": "Relación de aspecto preferida",
        "snes9x_overscan": "Recortar sobreexploración",
        "snes9x_mode7_hires": "Escala HD de Mode 7",
        "snes9x_mode7_hires_bilinear": "Filtrado HD de Mode 7",
        "snes9x_hires_blend": "Mezcla de alta resolución",
        "snes9x_blargg": "Filtro NTSC Blargg",
        "snes9x_audio_interpolation": "Interpolación de audio",
        "snes9x_up_down_allowed": "Permitir direcciones opuestas",
        "snes9x_overclock_superfx": "Overclock de SuperFX",
        "snes9x_superfx_timing": "Tiempos SuperFX (experimental)",
        "snes9x_overclock_cycles": "Reducir ralentizaciones (inseguro)",
        "snes9x_reduce_sprite_flicker": "Reducir parpadeo (inseguro)",
        "snes9x_randomize_memory": "Aleatorizar memoria (inseguro)",
        "snes9x_block_invalid_vram_access": "Bloquear accesos VRAM inválidos",
        "snes9x_echo_buffer_hack": "Arreglo del búfer de eco (inseguro)",
        "snes9x_show_lightgun_settings": "Mostrar ajustes de pistola de luz",
        "snes9x_lightgun_mode": "Modo de pistola",
        "snes9x_superscope_reverse_buttons": "Invertir botones de Super Scope",
        "snes9x_superscope_crosshair": "Mira de Super Scope",
        "snes9x_superscope_color": "Color de Super Scope",
        "snes9x_justifier1_crosshair": "Mira de Justifier 1",
        "snes9x_justifier1_color": "Color de Justifier 1",
        "snes9x_justifier2_crosshair": "Mira de Justifier 2",
        "snes9x_justifier2_color": "Color de Justifier 2",
        "snes9x_rifle_crosshair": "Mira del rifle M.A.C.S.",
        "snes9x_rifle_color": "Color del rifle M.A.C.S.",
        "snes9x_msu1_enhanced_audio": "Audio mejorado MSU-1",
        "snes9x_show_advanced_av_settings": "Mostrar ajustes avanzados de audio/video",
        "snes9x_layer_1": "Mostrar capa 1",
        "snes9x_layer_2": "Mostrar capa 2",
        "snes9x_layer_3": "Mostrar capa 3",
        "snes9x_layer_4": "Mostrar capa 4",
        "snes9x_layer_5": "Mostrar capa de sprites",
        "snes9x_gfx_transp": "Activar transparencias",
        "snes9x_sndchan_volume_1": "Volumen del canal de sonido 1 (%)",
        "snes9x_sndchan_volume_2": "Volumen del canal de sonido 2 (%)",
        "snes9x_sndchan_volume_3": "Volumen del canal de sonido 3 (%)",
        "snes9x_sndchan_volume_4": "Volumen del canal de sonido 4 (%)",
        "snes9x_sndchan_volume_5": "Volumen del canal de sonido 5 (%)",
        "snes9x_sndchan_volume_6": "Volumen del canal de sonido 6 (%)",
        "snes9x_sndchan_volume_7": "Volumen del canal de sonido 7 (%)",
        "snes9x_sndchan_volume_8": "Volumen del canal de sonido 8 (%)",
    },
}

INFOS_ES = {
    "gambatte": {
        "gambatte_gb_colorization": "Activa la colorización de juegos de Game Boy. 'Automático' elige la mejor paleta; 'GBC' usa la paleta Game Boy Color del juego si existe; 'SGB' usa la de Super Game Boy; 'Interna' usa 'Paleta interna'; 'Personalizada' carga una paleta del usuario.",
        "gambatte_gb_internal_palette": "Paleta usada para colorizar juegos de Game Boy cuando 'Colorización GB' está en 'Interna', o en 'Automático' si el juego no tiene paleta SGB/GBC definida.",
        "gambatte_gb_palette_twb64_1": "Elige la paleta interna cuando 'Paleta interna' es 'TWB64 - Paquete 1'.",
        "gambatte_gb_palette_twb64_2": "Elige la paleta interna cuando 'Paleta interna' es 'TWB64 - Paquete 2'.",
        "gambatte_gb_palette_twb64_3": "Elige la paleta interna cuando 'Paleta interna' es 'TWB64 - Paquete 3'.",
        "gambatte_gb_palette_pixelshift_1": "Elige la paleta interna cuando 'Paleta interna' es 'PixelShift - Paquete 1'.",
        "gambatte_gbc_color_correction": "Ajusta los colores para imitar la pantalla del Game Boy Color real. 'Solo GBC' solo la aplica a juegos de Game Boy Color; 'Siempre' la aplica a todo.",
        "gambatte_gbc_color_correction_mode": "'Preciso' imita el panel LCD real; 'Rápido' solo oscurece y reduce la saturación (para equipos lentos).",
        "gambatte_gbc_frontlight_position": "Simula la luz sobre el panel del Game Boy Color: 'Central' es el estándar, 'Arriba' aclara y 'Abajo' oscurece. Solo aplica en modo 'Preciso'.",
        "gambatte_dark_filter_level": "Reduce el brillo según la luminosidad para evitar fatiga visual en pantallas modernas.",
        "gambatte_mix_frames": "Simula la estela del LCD. 'Simple' mezcla 50:50 el fotograma actual y el anterior; 'Estela LCD' imita tiempos de respuesta reales.",
        "gambatte_audio_resampler": "'Sinc' da la mayor calidad; 'Coseno' rinde mejor en equipos lentos.",
        "gambatte_gb_hwmode": "'Automático' es lo recomendado; 'GBA' desbloquea funciones extra en ciertos juegos GBC mejorados para GBA.",
        "gambatte_gb_bootloader": "Activa el logo de inicio original de Game Boy / Game Boy Color.",
        "gambatte_up_down_allowed": "Permite pulsar izquierda y derecha (o arriba y abajo) a la vez; puede causar fallos de movimiento.",
        "gambatte_turbo_period": "Intervalo de repetición (en fotogramas) al mantener Turbo A/B.",
        "gambatte_rumble_level": "Activa la vibración en juegos compatibles (Pokémon Pinball, Perfect Dark...).",
    },
    "mgba": {
        "mgba_gb_model": "Ejecuta el juego con un modelo de Game Boy específico; 'Autodetectar' elige el más adecuado.",
        "mgba_use_bios": "Usa el BIOS/arranque oficial si está presente en el directorio de sistema.",
        "mgba_skip_bios": "Omite la animación de inicio al usar un BIOS oficial.",
        "mgba_gb_colors": "Paleta usada en juegos de Game Boy sin paleta GBC/SGB o al forzar el modelo Game Boy.",
        "mgba_gb_colors_preset": "Usa las paletas originales de Game Boy Color o Super Game Boy en juegos compatibles.",
        "mgba_sgb_borders": "Muestra los bordes de Super Game Boy en juegos mejorados para SGB.",
        "mgba_color_correction": "Ajusta los colores para imitar la pantalla real de GBA/GBC.",
        "mgba_interframe_blending": "Simula la estela LCD. 'Simple' mezcla 50:50; 'Inteligente' solo en píxeles con parpadeo; 'Estela LCD' imita tiempos de respuesta reales.",
        "mgba_audio_low_pass_filter": "Suaviza el audio generado con un filtro pasa-bajos.",
        "mgba_audio_low_pass_range": "Frecuencia de corte del filtro pasa-bajos; a mayor valor, filtro más fuerte.",
        "mgba_allow_opposing_directions": "Permite izquierda+derecha (o arriba+abajo) a la vez; puede causar fallos de movimiento.",
        "mgba_solar_sensor_level": "Intensidad de luz ambiental para juegos con sensor solar (serie Boktai).",
        "mgba_force_gbp": "Permite la vibración en juegos con el logo de Game Boy Player; puede causar parpadeos o retrasos.",
        "mgba_idle_optimization": "Optimiza bucles de espera del CPU para reducir la carga; recomendado en equipos lentos.",
        "mgba_frameskip": "Omite fotogramas para evitar cortes de audio; 'Automático' lo decide según el búfer de audio.",
        "mgba_frameskip_threshold": "Ocupación mínima del búfer de audio para empezar a saltar fotogramas.",
        "mgba_frameskip_interval": "Fotogramas omitidos tras cada fotograma dibujado (0 = 60 fps, 1 = 30 fps...).",
    },
    "nestopia": {
        "nestopia_favored_system": "Sistema a usar cuando la imagen no lo especifica y no está en NstDatabase.xml. Solo aplica con 'Forzar sistema' en 'Automático'. Requiere reinicio.",
        "nestopia_force_system": "Ignora el sistema pedido por la imagen y usa este. Cambiarlo reinicia el juego.",
        "nestopia_fds_auto_insert": "Inserta automáticamente el primer disco FDS al reiniciar.",
        "nestopia_fds_savefile_format": "Formato de los archivos de guardado de juegos FDS. Úsalo con precaución: puede sobrescribir o borrar partidas existentes.",
        "nestopia_blargg_ntsc_filter": "Activa los filtros NTSC de Blargg.",
        "nestopia_palette": "Paleta de color a usar; con 'Personalizada' se lee 'custom.pal' del directorio del sistema.",
        "nestopia_overscan_v_top": "Oculta la basura vertical superior que quedaría tras el marco de un televisor.",
        "nestopia_overscan_v_bottom": "Oculta la basura vertical inferior que quedaría tras el marco de un televisor.",
        "nestopia_overscan_h_left": "Oculta la basura horizontal izquierda que quedaría tras el marco de un televisor.",
        "nestopia_overscan_h_right": "Oculta la basura horizontal derecha que quedaría tras el marco de un televisor.",
        "nestopia_aspect": "Relación de aspecto del contenido; 'Automático' detecta la región con NstDatabase.xml ('NTSC' por omisión).",
        "nestopia_audio_filter": "Aproxima la etapa analógica del hardware real (pasa-altos de 220 Hz y pasa-bajos de 14 kHz).",
        "nestopia_show_advanced_av_settings": "Muestra los controles de volumen por canal de audio.",
        "nestopia_audio_vol_sq1": "Ajusta el volumen del canal Cuadrada 1.",
        "nestopia_audio_vol_sq2": "Ajusta el volumen del canal Cuadrada 2.",
        "nestopia_audio_vol_tri": "Ajusta el volumen del canal Triangular.",
        "nestopia_audio_vol_noise": "Ajusta el volumen del canal Ruido.",
        "nestopia_audio_vol_dpcm": "Ajusta el volumen del canal DPCM.",
        "nestopia_audio_vol_fds": "Ajusta el volumen del canal FDS.",
        "nestopia_audio_vol_mmc5": "Ajusta el volumen del canal MMC5.",
        "nestopia_audio_vol_vrc6": "Ajusta el volumen del canal VRC6.",
        "nestopia_audio_vol_vrc7": "Ajusta el volumen del canal VRC7.",
        "nestopia_audio_vol_n163": "Ajusta el volumen del canal N163.",
        "nestopia_audio_vol_s5b": "Ajusta el volumen del canal S5B.",
        "nestopia_select_adapter": "Selecciona manualmente el adaptador de 4 jugadores si el juego no lo detecta.",
        "nestopia_button_shift": "Rota A/B/X/Y en sentido horario.",
        "nestopia_arkanoid_device": "Dispositivo usado como paleta de Arkanoid.",
        "nestopia_arkanoid_paddle_range": "Rango de movimiento de la paleta de Arkanoid.",
        "nestopia_zapper_device": "Dispositivo usado como pistola Zapper.",
        "nestopia_show_crosshair": "Muestra la mira al usar la pistola Zapper.",
        "nestopia_turbo_pulse": "Velocidad del pulso turbo para los botones Turbo A/B.",
        "nestopia_nospritelimit": "Elimina el límite de 8 sprites por línea.",
        "nestopia_dmc_pop_reducer": "Suaviza los saltos grandes del nivel DMC que se oyen como chasquidos.",
        "nestopia_genie_distortion": "Simula la distorsión de sonido que provocaba el Game Genie.",
        "nestopia_ram_power_state": "Valor de la RAM al encender; algunos juegos lo usan para generar números aleatorios.",
    },
    "snes9x": {
        "snes9x_region": "Región del sistema: 'PAL' a 50 Hz y 'NTSC' a 60 Hz; la región incorrecta cambia la velocidad del juego.",
        "snes9x_aspect": "Relación de aspecto del contenido.",
        "snes9x_overscan": "Quita los bordes superior e inferior que el juego no usa; 'Automático' detecta unos 8 píxeles.",
        "snes9x_mode7_hires": "Dibuja los fondos Mode 7 con mayor resolución horizontal (2x/4x); las variantes _hv también remuestrean en vertical.",
        "snes9x_mode7_hires_bilinear": "Filtro de muestreo para Mode 7 HD: 'Estable' evita parpadeo; 'Suave' es bilineal completo.",
        "snes9x_hires_blend": "Mezcla píxeles adyacentes en modo 512x448; necesario para transparencias en algunos juegos.",
        "snes9x_blargg": "Aplica un filtro de video que imita señales de televisión NTSC.",
        "snes9x_audio_interpolation": "'Gaussiana' reproduce el sonido original; 'Cúbica' y 'Sinc' conservan más agudos.",
        "snes9x_up_down_allowed": "Permite izquierda+derecha (o arriba+abajo) a la vez; puede causar fallos de movimiento.",
        "snes9x_overclock_superfx": "Multiplicador de frecuencia del coprocesador SuperFX; puede mejorar la velocidad o causar errores de tiempo.",
        "snes9x_superfx_timing": "'Compatibilidad' usa el presupuesto por línea de snes9x2010; 'Derivado del hardware' cobra a cada instrucción su coste real de ciclos GSU. Más preciso, menos probado.",
        "snes9x_overclock_cycles": "Overclock del CPU de SNES; puede colgar juegos. Usa 'Ligero' o 'Compatible' solo si hace falta.",
        "snes9x_reduce_sprite_flicker": "Aumenta el número de sprites que pueden dibujarse a la vez.",
        "snes9x_randomize_memory": "Aleatoriza la RAM al iniciar; algunos juegos la usan como generador aleatorio.",
        "snes9x_block_invalid_vram_access": "Algunos juegos homebrew o ROM hacks requieren desactivarlo.",
        "snes9x_echo_buffer_hack": "Algunos ROM hacks antiguos de música requieren activarlo.",
        "snes9x_show_lightgun_settings": "Muestra los ajustes de Super Scope / Justifier / rifle M.A.C.S.",
        "snes9x_lightgun_mode": "'Pistola' se controla con el ratón; 'Pantalla táctil' usa entrada táctil.",
        "snes9x_superscope_reverse_buttons": "Intercambia los botones 'Disparar' y 'Cursor' del Super Scope.",
        "snes9x_superscope_crosshair": "Tamaño de la mira en pantalla.",
        "snes9x_superscope_color": "Color de la mira en pantalla.",
        "snes9x_justifier1_crosshair": "Tamaño de la mira en pantalla.",
        "snes9x_justifier1_color": "Color de la mira en pantalla.",
        "snes9x_justifier2_crosshair": "Tamaño de la mira en pantalla.",
        "snes9x_justifier2_color": "Color de la mira en pantalla.",
        "snes9x_rifle_crosshair": "Tamaño de la mira en pantalla.",
        "snes9x_rifle_color": "Color de la mira en pantalla.",
        "snes9x_msu1_enhanced_audio": "Ejecuta el audio a 44.1 kHz con juegos MSU-1; desactivado reduce la salida a ~32 kHz.",
        "snes9x_show_advanced_av_settings": "Muestra capas de video, transparencias y volumen por canal.",
    },
}

# Values that stay as-is because they are palette names, numbers or brands.
KEEP_PATTERNS = [
    re.compile(r"^[0-9]+%?$"),
    re.compile(r"^(TWB64|PixelShift) "),
    re.compile(r"^(GB|GBC|SGB) - "),
    re.compile(r"^SGB \d-[A-H]$"),
    re.compile(r"^GBC .*[↑↓←→]"),
    re.compile(r"^SGB \d-[A-H]$"),
    re.compile(r"^(GBC|GB) (Blue|Brown|Dark Blue|Dark Brown|Dark Green|Grayscale|Green|Inverted|Orange|Pastel Mix|Red|Yellow|Pale Yellow|Gray|Reverse)"),
]

KEEP_EXACT = {
    "nestopia_palette": {
        "Royaltea", "CXA2025AS (US)", "CXA2025AS (JP)", "Consumer", "Canonical",
        "Alternative", "PAL", "Digital Prime FBX", "Magnum FBX", "Smooth V2 FBX",
        "Composite Direct FBX", "PVM-style D93 FBX", "NTSC hardware FBX",
        "NES Classic FBx (fixed)", "Restored Wii VC", "Wii Virtual Console",
    },
}

# Console/platform names and raw hex values that stay untranslated everywhere.
KEEP_LABELS = {
    "GB", "GBC", "SGB", "GBA", "NES", "SNES", "Famicom", "NTSC", "PAL",
    "Game Boy", "Game Boy Color", "Game Boy Advance", "Super Game Boy",
    "Super Game Boy Color", "0x00", "0xFF", "RGB",
}


def is_kept(option_key, label):
    if label in KEEP_EXACT.get(option_key, set()) or label in KEEP_LABELS:
        return True
    for pat in KEEP_PATTERNS:
        if pat.match(label):
            return True
    return False


def gd_quote(text):
    return json.dumps(text, ensure_ascii=False)


def gd_dict(d, indent):
    pad = "\t" * indent
    lines = ["{"]
    for k in d:
        lines.append(pad + "\t" + gd_quote(k) + ": " + gd_quote(d[k]) + ",")
    lines.append(pad + "}")
    return "\n".join(lines)


def gd_nested(nested, indent):
    pad = "\t" * indent
    lines = ["{"]
    for core in sorted(nested):
        lines.append(pad + "\t" + gd_quote(core) + ": " + gd_dict(nested[core], indent + 1) + ",")
    lines.append(pad + "}")
    return "\n".join(lines)


def main():
    with open(FIXTURE, "r", encoding="utf-8") as fh:
        fixture = json.load(fh)
    missing = []
    values_by_core = {}
    for core, defs in fixture.items():
        labels = LABELS_ES.setdefault(core, {})
        infos = INFOS_ES.setdefault(core, {})
        values = dict(VALUES_ES_COMMON)
        values.update(VALUES_ES_BY_CORE.get(core, {}))
        out_values = {}
        for d in defs:
            key = d["key"]
            if not labels.get(key):
                missing.append(core + " label " + key)
            english_info = d.get("info", "")
            if english_info and not infos.get(key):
                missing.append(core + " info " + key)
            for v in d["values"]:
                label = v["label"]
                if label in values:
                    out_values[label] = values[label]
                elif is_kept(key, label):
                    continue
                else:
                    missing.append(core + " value " + key + " -> " + label)
        values_by_core[core] = out_values
    if missing:
        print("Missing es_MX translations:", file=sys.stderr)
        for m in missing:
            print("  " + m, file=sys.stderr)
        sys.exit(1)

    # Only emit labels/infos the fixture actually uses.
    used_labels = {}
    used_infos = {}
    for core, defs in fixture.items():
        used_labels[core] = {}
        used_infos[core] = {}
        for d in defs:
            k = d["key"]
            if LABELS_ES[core].get(k):
                used_labels[core][k] = LABELS_ES[core][k]
            if d.get("info", "") and INFOS_ES[core].get(k):
                used_infos[core][k] = INFOS_ES[core][k]

    out = []
    out.append("extends RefCounted")
    out.append("")
    out.append("## es_MX translations for the core option definitions reported by the four")
    out.append("## pinned cores (Nestopia, Snes9x, mGBA, Gambatte). Generated by")
    out.append("## scripts/gen_core_options_i18n.py from tests/fixtures/core_options_en.json;")
    out.append("## do not edit by hand. Core definitions stay English in the cache and")
    out.append("## stored overrides use the core's own values; translate only for display.")
    out.append("")
    out.append("const CATEGORIES := " + gd_dict(CATEGORIES_ES, 0).replace("\n\t", "\n\t") + "")
    out.append("")
    out.append("const LABELS := " + gd_nested(used_labels, 0) + "")
    out.append("")
    out.append("const INFOS := " + gd_nested(used_infos, 0) + "")
    out.append("")
    out.append("const VALUES := " + gd_nested(values_by_core, 0) + "")
    out.append("")
    out.append("")
    out.append("static func _norm_core(core_key: String) -> String:")
    out.append("\tvar key := core_key")
    out.append("\tif key.ends_with(\"_libretro\"):")
    out.append("\t\tkey = key.substr(0, key.length() - \"_libretro\".length())")
    out.append("\treturn key")
    out.append("")
    out.append("")
    out.append("## Returns a display copy of definitions for locale. For any locale other")
    out.append("## than es_MX the input array is returned unchanged (deep duplicate).")
    out.append("static func localize(core_key: String, definitions: Array, locale: String) -> Array:")
    out.append("\tif locale != \"es_MX\":")
    out.append("\t\treturn definitions.duplicate(true)")
    out.append("\tvar core := _norm_core(core_key)")
    out.append("\tvar labels: Dictionary = LABELS.get(core, {})")
    out.append("\tvar infos: Dictionary = INFOS.get(core, {})")
    out.append("\tvar values: Dictionary = VALUES.get(core, {})")
    out.append("\tvar out: Array = []")
    out.append("\tfor raw_definition: Variant in definitions:")
    out.append("\t\tif not raw_definition is Dictionary:")
    out.append("\t\t\tcontinue")
    out.append("\t\tvar definition: Dictionary = (raw_definition as Dictionary).duplicate(true)")
    out.append("\t\tvar key := str(definition.get(\"key\", \"\"))")
    out.append("\t\tif labels.has(key):")
    out.append("\t\t\tdefinition[\"label\"] = labels[key]")
    out.append("\t\tif infos.has(key):")
    out.append("\t\t\tdefinition[\"info\"] = infos[key]")
    out.append("\t\tvar category := str(definition.get(\"category_key\", \"\"))")
    out.append("\t\tif CATEGORIES.has(category):")
    out.append("\t\t\tdefinition[\"category_label\"] = CATEGORIES[category]")
    out.append("\t\telif category.is_empty() and str(definition.get(\"category_label\", \"\")) == \"\":")
    out.append("\t\t\tdefinition[\"category_label\"] = \"\"")
    out.append("\t\tvar localized_values: Array = []")
    out.append("\t\tfor raw_value: Variant in definition.get(\"values\", []):")
    out.append("\t\t\tif not raw_value is Dictionary:")
    out.append("\t\t\t\tcontinue")
    out.append("\t\t\tvar entry: Dictionary = (raw_value as Dictionary).duplicate(true)")
    out.append("\t\t\tvar label := str(entry.get(\"label\", \"\"))")
    out.append("\t\t\tif values.has(label):")
    out.append("\t\t\t\tentry[\"label\"] = values[label]")
    out.append("\t\t\tlocalized_values.append(entry)")
    out.append("\t\tdefinition[\"values\"] = localized_values")
    out.append("\t\tout.append(definition)")
    out.append("\treturn out")
    out.append("")
    with open(TARGET, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(out))
    print("wrote " + TARGET)


if __name__ == "__main__":
    main()
