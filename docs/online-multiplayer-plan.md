# Plan de multijugador en línea

## Alcance inicial

- Partidas privadas de 2 a 4 jugadores.
- Un personaje por equipo para la primera versión en línea.
- El anfitrión mantiene la autoridad de la partida.
- Mantener el juego local existente; se podrá ampliar después para que un equipo conecte varios mandos.
- El repositorio tiene un preset de exportación Web.
- Supuesto provisional para avanzar: navegador y un jugador por conexión. La arquitectura puede revisarse si se decide priorizar una build de PC o varios mandos por conexión.

## Tareas

### 1. Preparar una interfaz de entrada por jugador — código preparado

- Encapsular el dispositivo local en una fuente de entrada propia del personaje.
- Mover movimiento, dash y ataque a esa interfaz, sin cambiar el comportamiento local.
- Definir un frame serializable con dirección, acciones sostenidas y eventos de pulsación/liberación.
- Dejar puntos de captura y aplicación para conectar el envío de frames en la siguiente fase.
- Falta validación de ejecución; no se ejecutaron pruebas en esta fase.

### 2. Transporte y conexión — base de desarrollo implementada

- Elegido como supuesto provisional: navegador, WebRTC cliente-anfitrión.
- `OnlineSession` ya genera o une una sala por código y establece WebRTC mediante señalización WebSocket.
- En Godot de escritorio, `OnlineSession` inicia automáticamente el servidor local de señalización cuando la URL apunta a localhost. El servidor admite salas de hasta cuatro conexiones y códigos de seis caracteres.
- La pantalla de Home ya puede crear o unir una sala por código y mostrar a los participantes.
- Pendiente: desplegar la señalización con TLS/WSS y configurar TURN para conexiones por Internet y redes restrictivas.
- Instalada la extensión oficial `webrtc-native` 1.2.0 estable para Godot 4.3+; `OnlineSession` la carga en escritorio al iniciar.
- Validado en Godot 4.7.2 con dos procesos: la segunda instancia se unió a la sala y el anfitrión registró el peer 2 (`room_members = [1, 2]`).
- El lobby informa si falta la extensión nativa WebRTC. En Web, Godot incluye WebRTC sin esa extensión.

### Probar el servicio de señalización local

Con Godot instalado, iniciar el nodo servidor en una terminal desde la carpeta del proyecto:

```powershell
godot --headless --path . res://src/networking/SignalingServer.tscn
```

El juego apunta por defecto a `ws://127.0.0.1:9080`. Solo sirve en la misma computadora mientras se desarrolla; para amigos por Internet, el siguiente despliegue necesitará un dominio con `wss://` y un servidor TURN para cubrir conexiones restrictivas.

### Probar gratis entre dos redes distintas

Para una prueba privada, se puede conectar ambas computadoras a la misma red de Tailscale. Su plan Personal gratuito admite hasta seis usuarios, y Tailscale intenta una conexión directa o usa un relay cuando la red lo necesita. Ambos jugadores deben instalar Tailscale y unirse a esa red.

1. En la computadora anfitriona, obtener su IP de Tailscale (`tailscale ip -4`).
2. En las copias del proyecto de ambas computadoras, cambiar `online/signaling_url` a `ws://IP_DE_TAILSCALE_DEL_ANFITRION:9080`.
3. Ejecutar el juego normalmente. La instancia anfitriona reconoce que esa IP pertenece a su equipo e inicia allí el servidor de salas; el otro equipo solo se conecta.
4. Si Windows pregunta, permitir la conexión de Godot en la red de Tailscale. La sala debería aparecer usando el código habitual.

Esto sirve para probar entre redes sin alquilar infraestructura. Los amigos necesitarán Tailscale instalado y acceso a la misma red privada; para que el juego funcione sin ese programa, más adelante habrá que desplegar señalización pública con WSS y TURN.

### Preparar partidas entre redes distintas

- La URL del servicio de salas se configura con `online/signaling_url`.
- Los servidores STUN/TURN se configuran con `online/ice_servers`, que debe contener una lista de diccionarios WebRTC. Ejemplo de TURN: `{ "urls": ["turn:turn.example.com:3478?transport=udp"], "username": "...", "credential": "..." }`.
- `SignalingServer.tscn` habla WebSocket sin TLS; para publicarlo se necesita un proxy TLS que ofrezca `wss://` y reenvíe al puerto 9080.
- La IP WAN observada está dentro del rango de CGNAT. Para jugar desde redes distintas, usar un servidor público de señalización y TURN en vez de depender del reenvío de puertos del router de casa.

### 3. Lobby y roster compartido

- [x] Conectar Home a crear/unirse por código y mostrar a los miembros conectados en la sala.
- [x] Representar cada jugador por identidad de red y puesto global; solo el jugador local tiene dispositivo de entrada.
- [x] Replicar personaje elegido y estado de listo; el anfitrión valida las opciones recibidas.
- [x] El anfitrión inicia la pantalla compartida de selección de personajes cuando hay al menos dos conexiones.
- [x] Cuando todos están listos, el anfitrión confirma el inicio y ambos clientes cargan la partida, crean el roster completo y ejecutan la cuenta regresiva.
- [x] Enviar al anfitrión los frames de entrada de cada jugador y retransmitirlos a la sala. El movimiento, dash y ataque remoto ya reciben esos controles.
- [x] El anfitrión difunde cada 50 ms posición, velocidad, orientación, estado de movimiento y dirección de apuntado; los clientes corrigen sus personajes con esos datos.
- [ ] Autorizar y sincronizar daño, proyectiles, vidas, peligros de arena y resultado desde el anfitrión.

### 4. Partida autoritativa

- El anfitrión retransmite las entradas y publica snapshots de los personajes cada 50 ms. Todos los clientes aún ejecutan la simulación local; los snapshots corrigen la posición y el estado visible.
- Ajustar el suavizado con pruebas entre instancias y diferentes latencias.
- Autorizar daño, proyectiles, armas, vidas, recompensas, peligros de arena y resultado desde el anfitrión.
- Sincronizar los eventos aleatorios del anfitrión para evitar que cada equipo cree una arena diferente.

### 5. Ciclo de partida y robustez

- Sincronizar selección, tutorial/contador, comienzo, resultado y revancha.
- Cambiar la pausa para que no congele la partida de todos desde un cliente.
- Resolver desconexión, salida del anfitrión y limpieza de sala.
- Revisar controles locales, internet, latencia, exportación y despliegue del servicio elegido.

## Decisiones pendientes

1. Confirmar si el supuesto inicial (navegador y un jugador por conexión) sigue siendo el objetivo.
2. Elegir dónde desplegar el servicio de señalización público con WSS/TLS y un servidor TURN.

## Registro

- 21/12/2026: creada la división por fases. Se empieza por abstraer los controles, una tarea independiente de la elección del transporte.
- 21/12/2026: movimiento, dash y ataques ahora consultan `PlayerInputSource`, que conserva la lectura local y produce/aplica frames serializables. No se cambió la escena/exportación.
- 21/12/2026: agregados `OnlineSession` y `SignalingServer.tscn`. Transporte WebRTC/cliente-anfitrión con código de sala; el servidor local solo señaliza SDP/ICE. Aún no conectado al flujo de pantallas ni al juego.
- 21/12/2026: Home tiene entrada ONLINE y sala con código/miembros; el preset local sigue apuntando al servidor `ws://127.0.0.1:9080`.
- 21/12/2026: se comparte el roster de hasta cuatro conexiones, la selección de personajes y el estado listo. El anfitrión puede iniciar la pantalla de selección. Falta sincronizar la partida real y desplegar la señalización pública.
- 22/12/2026: tipado explícito del peer ID en el lobby para corregir un error de inferencia al ejecutar. `Main.tscn` vuelve a arrancar; siguen pendientes las pruebas con dos clientes y la extensión WebRTC nativa para escritorio.
- 22/12/2026: la app de escritorio inicia la señalización local al crear o unirse a una sala en localhost. Instalada y cargada la extensión nativa estable; dos procesos se unieron y el anfitrión registró al segundo peer en la sala.
- 22/12/2026: la selección online ahora espera a que el anfitrión confirme cuando todos estén listos. El inicio se replica y ambos procesos cargan `Main.tscn` con dos personajes; falta replicar movimiento y combate.
- 22/12/2026: agregados frames de control retransmitidos por el anfitrión y snapshots de personajes a 20 Hz. Godot 4.7.2 cargó `Main.tscn` sin errores de script. El daño, vidas, proyectiles, eventos de arena y resultado todavía requieren autoridad y sincronización del anfitrión.
