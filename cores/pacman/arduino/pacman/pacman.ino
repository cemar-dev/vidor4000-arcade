// Carica il bitstream, legge le ROM di Pac-Man dalla microSD della MKR MEM
// Shield (cartella /arcade/pacman), le invia alla FPGA e poi passa i comandi.
// Senza ROM sul televisore resta la schermata di prova, che funziona lo
// stesso con i comandi.
//
//   COMANDI_USB 1  controller PS4 o tastiera USB (anche wireless con
//                  ricevitore) collegati alla Vidor con un cavo a Y
//                  alimentato. Serve la libreria "USB Host Library SAMD".
//                  Il monitor seriale non c'e'. Per ricaricare lo sketch
//                  premere due volte il tasto reset della scheda.
//                      PS4: frecce o levetta sinistra, Share = moneta,
//                           Options = 1 giocatore, Triangolo = 2 giocatori,
//                           tasto PS = pausa
//                      Tastiera: frecce, 5 = moneta, 1 e 2 = giocatori,
//                           P = pausa, F12 = reset
//   COMANDI_USB 0  monitor seriale (115200): mostra lo stato delle ROM.
//                  Comandi: w a s d = direzioni, 5, 1, 2, p, r = reset
//
// app.h e signature.h sono generati dal workflow di compilazione.
// Vidor*, jtag_host*, libxsvf.h e tap.c vengono da VidorPeripherals (LGPL 2.1).

#include <SPI.h>
#include <SD.h>
#include "VidorMailbox.h"

#define COMANDI_USB 1

#if COMANDI_USB
#include <hidboot.h>
#include <PS4USB.h>
#endif

__attribute__((used, section(".fpga_bitstream_signature")))
const unsigned char signatures[4096] = {
#include "signature.h"
};

__attribute__((used, section(".fpga_bitstream")))
const unsigned char bitstream[] = {
#include "app.h"
};

extern void enableFpgaClock();

const int PIN_SD_CS = 4;
const int PIN_FLASH_CS = 5;    // flash della MEM Shield: non usata
const int PIN_ROM_OK = 3;      // pilotato dalla FPGA
const int PIN_MOSI_SHIELD = 8;

struct Rom {
  const char *nome;
  unsigned int dimensione;
};

// l'ordine e' quello che si aspetta la FPGA
const Rom ROM[] = {
  { "/arcade/pacman/pacman.6e", 4096 },    // programma
  { "/arcade/pacman/pacman.6f", 4096 },
  { "/arcade/pacman/pacman.6h", 4096 },
  { "/arcade/pacman/pacman.6j", 4096 },
  { "/arcade/pacman/pacman.5e", 4096 },    // caratteri
  { "/arcade/pacman/pacman.5f", 4096 },    // sprite
  { "/arcade/pacman/82s123.7f", 32 },      // colori
  { "/arcade/pacman/82s126.4a", 256 },     // tabella dei colori
  { "/arcade/pacman/82s126.1m", 256 },     // forme d'onda dell'audio
};

// IN0 della scheda
const uint8_t SU = 0x01, SINISTRA = 0x02, DESTRA = 0x04, GIU = 0x08;
const uint8_t MONETA = 0x20;
// comandi
const uint8_t START1 = 0x01, START2 = 0x02, RESET_GIOCO = 0x04, PAUSA = 0x08;

bool avviato = false;
bool d8Libero = false;
bool inviate = false;
String statoRom = "in attesa";

// La FPGA parte con l'immagine di fabbrica: via JTAG le si dice
// di passare al nostro bitstream
bool avviaProgetto() {
  if (!VidorMailbox.begin()) return false;
  uint32_t comando = 3;
  VidorMailbox.sendEvent(&comando, 1);
  delay(1000);
  VidorMailbox.end();
  return true;
}

// controlla che i file ci siano e abbiano la dimensione giusta
bool controllaRom() {
  if (!SD.begin(PIN_SD_CS)) {
    statoRom = "microSD non trovata";
    return false;
  }
  for (const Rom &r : ROM) {
    File f = SD.open(r.nome);
    if (!f) {
      statoRom = String("manca ") + r.nome;
      return false;
    }
    unsigned long n = f.size();
    f.close();
    if (n != r.dimensione) {
      statoRom = String(r.nome) + ": " + n + " byte invece di " + r.dimensione;
      return false;
    }
  }
  return true;
}

// "PACR", 25120 byte di ROM, somma a 16 bit (circa 2 secondi)
bool inviaRom() {
  if (!controllaRom()) return false;

  uint16_t somma = 0;
  uint8_t blocco[256];
  bool completo = true;

  Serial1.print("PACR");
  for (const Rom &r : ROM) {
    File f = SD.open(r.nome);
    unsigned int resto = r.dimensione;
    while (resto > 0) {
      unsigned int voluti = min(resto, (unsigned int)sizeof(blocco));
      int n = f ? f.read(blocco, voluti) : 0;
      if (n <= 0) {
        // si completa comunque l'invio, cosi' la FPGA non resta a meta'
        completo = false;
        memset(blocco, 0, sizeof(blocco));
        n = voluti;
      }
      for (int i = 0; i < n; i++) somma += blocco[i];
      Serial1.write(blocco, n);
      resto -= n;
    }
    if (f) f.close();
  }
  if (!completo) somma++;          // la FPGA deve rifiutarle
  Serial1.write(somma & 0xFF);
  Serial1.write(somma >> 8);
  Serial1.flush();
  delay(50);

  if (!completo) {
    statoRom = "errore di lettura della microSD";
    return false;
  }
  if (!digitalRead(PIN_ROM_OK)) {
    statoRom = "la FPGA non le ha accettate";
    return false;
  }
  statoRom = "OK";
  return true;
}

// ---------------------------------------------------------------
// Comandi: $AA, IN0, comandi, controllo
// ---------------------------------------------------------------
void invia(uint8_t in0, uint8_t comandi) {
  static uint8_t in0Prima = 0, comandiPrima = 0;
  static unsigned long quando = 0;
  bool uguali = in0 == in0Prima && comandi == comandiPrima;
  // gli stati uguali si ripetono ogni tanto, se un byte si perdesse
  if (millis() - quando < (uguali ? 100UL : 5UL)) return;
  uint8_t m[4] = { 0xAA, in0, comandi, (uint8_t)(in0 ^ comandi ^ 0x55) };
  Serial1.write(m, sizeof(m));
  in0Prima = in0;
  comandiPrima = comandi;
  quando = millis();
}

bool pausa = false;

#if COMANDI_USB

USBHost usb;

uint8_t tastiIn0 = 0, tastiComandi = 0;

class Lettore : public HIDReportParser {
public:
  void Parse(HID *hid, uint32_t isRptId, uint32_t len, uint8_t *buf) {
    static bool pPrima = false;
    if (len < 8 || buf[2] == 1) return;      // troppi tasti insieme
    uint8_t in0 = 0, comandi = 0;
    bool p = false;
    for (int i = 2; i < 8; i++) {
      switch (buf[i]) {
        case 0x52: in0 |= SU; break;
        case 0x51: in0 |= GIU; break;
        case 0x50: in0 |= SINISTRA; break;
        case 0x4F: in0 |= DESTRA; break;
        case 0x22: case 0x5D: in0 |= MONETA; break;        // 5
        case 0x1E: case 0x59: comandi |= START1; break;    // 1
        case 0x1F: case 0x5A: comandi |= START2; break;    // 2
        case 0x45: comandi |= RESET_GIOCO; break;          // F12
        case 0x13: p = true; break;                        // P
      }
    }
    if (p && !pPrima) pausa = !pausa;
    pPrima = p;
    tastiIn0 = in0;
    tastiComandi = comandi;
  }
};

// PS4USB::VIDPIDOK ha i parametri a 16 bit e la libreria SAMD non la chiama
// mai: il controller verrebbe provato prima come tastiera, e li' si ferma.
// Con i parametri a 32 bit il DS4 va subito al driver giusto.
class ControllerPS4 : public PS4USB {
public:
  ControllerPS4(USBHost *p) : PS4USB(p) {}
  uint32_t VIDPIDOK(uint32_t vid, uint32_t pid) override {
    return vid == PS4_VID && (pid == PS4_PID || pid == PS4_PID_SLIM);
  }
};

// la tastiera va registrata per prima: il driver del PS4 accetterebbe
// qualsiasi dispositivo HID
HIDBoot<HID_PROTOCOL_KEYBOARD> tastiera(&usb);
ControllerPS4 PS4(&usb);
Lettore lettore;

void leggiComandi() {
  usb.Task();
  uint8_t in0 = tastiIn0, comandi = tastiComandi;

  if (PS4.connected()) {
    int x = PS4.getAnalogHat(LeftHatX) - 128;
    int y = PS4.getAnalogHat(LeftHatY) - 128;
    // conta solo la direzione piu' marcata
    if (abs(x) > 50 || abs(y) > 50) {
      if (abs(x) > abs(y)) in0 |= x < 0 ? SINISTRA : DESTRA;
      else in0 |= y < 0 ? SU : GIU;
    }
    if (PS4.getButtonPress(UP)) in0 |= SU;
    if (PS4.getButtonPress(DOWN)) in0 |= GIU;
    if (PS4.getButtonPress(LEFT)) in0 |= SINISTRA;
    if (PS4.getButtonPress(RIGHT)) in0 |= DESTRA;
    if (PS4.getButtonPress(SHARE)) in0 |= MONETA;
    if (PS4.getButtonPress(OPTIONS)) comandi |= START1;
    if (PS4.getButtonPress(TRIANGLE)) comandi |= START2;
    if (PS4.getButtonClick(PS)) pausa = !pausa;
  }

  invia(in0, comandi | (pausa ? PAUSA : 0));
}

#else  // monitor seriale

void leggiComandi() {
  static uint8_t in0 = 0, comandi = 0;
  static unsigned long fine = 0;
  if (Serial.available()) {
    in0 = comandi = 0;
    switch (Serial.read()) {
      case 'w': in0 = SU; break;
      case 's': in0 = GIU; break;
      case 'a': in0 = SINISTRA; break;
      case 'd': in0 = DESTRA; break;
      case '5': in0 = MONETA; break;
      case '1': comandi = START1; break;
      case '2': comandi = START2; break;
      case 'r': comandi = RESET_GIOCO; break;
      case 'p': pausa = !pausa; break;
      default: return;
    }
    fine = millis() + 200;
  }
  if ((long)(millis() - fine) >= 0) in0 = comandi = 0;
  invia(in0, comandi | (pausa ? PAUSA : 0));
}

#endif

void setup() {
  pinMode(PIN_ROM_OK, INPUT);
  pinMode(LED_BUILTIN, OUTPUT);
  pinMode(PIN_FLASH_CS, OUTPUT);
  digitalWrite(PIN_FLASH_CS, HIGH);

#if !COMANDI_USB
  Serial.begin(115200);
#endif
  Serial1.begin(115200);   // verso la FPGA (D14)
  enableFpgaClock();
  avviato = avviaProgetto();

  // D8 (MOSI della shield) e' anche il piedino nCEO della FPGA: prima di
  // usarlo si controlla, solo leggendo, che la FPGA non lo tenga basso
  pinMode(PIN_MOSI_SHIELD, INPUT_PULLUP);
  delay(10);
  d8Libero = digitalRead(PIN_MOSI_SHIELD);
  pinMode(PIN_MOSI_SHIELD, INPUT);
  if (!d8Libero) statoRom = "D8 occupato dalla FPGA, microSD non usata";

  // le ROM prima dell'USB: con la scheda gia' inserita il gioco parte subito
  for (int i = 0; avviato && d8Libero && !inviate && i < 3; i++) {
    if (i) delay(300);
    inviate = inviaRom();
  }

#if COMANDI_USB
  usb.Init();
  tastiera.SetReportParser(0, &lettore);
#endif
}

void loop() {
  leggiComandi();

  // LED: fisso = ROM caricate, lento = schermata di prova,
  // veloce = la FPGA non risponde
  if (inviate) digitalWrite(LED_BUILTIN, HIGH);
  else digitalWrite(LED_BUILTIN, (millis() / (avviato ? 1000 : 100)) % 2);

#if !COMANDI_USB
  static String ultimoStato;
  String stato = avviato ? "" : "(JTAG non risponde) ";
  stato += "ROM: " + statoRom;
  if (Serial && stato != ultimoStato) {
    Serial.println(stato);
    ultimoStato = stato;
  }
#endif
}
