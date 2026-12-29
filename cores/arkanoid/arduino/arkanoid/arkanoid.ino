// Carica il bitstream, legge le ROM di Arkanoid dalla microSD della MKR MEM
// Shield (cartella /arcade/arkanoid), le invia alla FPGA e poi passa i
// comandi. Senza ROM invia la schermata di prova (prova.h).
//
//   COMANDI_USB 1  controller PS4 o tastiera USB collegati alla Vidor con un
//                  cavo a Y alimentato. Serve la libreria "USB Host Library
//                  SAMD". Il monitor seriale non c'e'. Per ricaricare lo
//                  sketch premere due volte il tasto reset della scheda.
//                      PS4: touchpad, levetta sinistra o frecce = manopola,
//                           X, quadrato, R1 o clic del touchpad = fuoco,
//                           Share = moneta, Options = 1 giocatore,
//                           Triangolo = 2 giocatori, tasto PS = pausa
//                      Tastiera: frecce, spazio = fuoco, 5 = moneta,
//                           1 e 2 = giocatori, P = pausa, F12 = reset
//   COMANDI_USB 0  monitor seriale (115200): mostra lo stato delle ROM.
//                  Comandi: a d = manopola, spazio = fuoco, 5, 1, 2, p, r
//
// app.h e signature.h sono generati dal workflow di compilazione.
// Vidor*, jtag_host*, libxsvf.h e tap.c vengono da VidorPeripherals (LGPL 2.1).

#include <SPI.h>
#include <SD.h>
#include "VidorMailbox.h"
#include "prova.h"

#define COMANDI_USB 1

// Velocita' della barra: aumentare o diminuire a piacere
const float PASSI_FRECCE = 260;    // passi al secondo con le frecce
const float PASSI_LEVETTA = 480;   // passi al secondo con la levetta a fondo
const float PASSI_TOUCHPAD = 0.17; // passi per ogni punto del touchpad (1920)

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
  unsigned long dimensione;
};

const Rom ROM[] = {
  { "/arcade/arkanoid/ic17.bin", 32768 },    // a75-01-1.ic17, programma
  { "/arcade/arkanoid/ic16.bin", 32768 },    // a75-11.ic16, programma
  { "/arcade/arkanoid/ic64.bin", 32768 },    // a75-03.ic64, grafica
  { "/arcade/arkanoid/ic63.bin", 32768 },    // a75-04.ic63
  { "/arcade/arkanoid/ic62.bin", 32768 },    // a75-05.ic62
  { "/arcade/arkanoid/ic14.bin", 2048 },     // arkanoid_68705p5.ic14
  { "/arcade/arkanoid/ic24.bin", 512 },      // a75-07.ic24, rosso
  { "/arcade/arkanoid/ic23.bin", 512 },      // a75-08.ic23, verde
  { "/arcade/arkanoid/ic22.bin", 512 },      // a75-09.ic22, blu
};
enum { IC17, IC16, IC64, IC63, IC62, IC14, IC24, IC23, IC22 };

// tasti
const uint8_t FUOCO = 0x01, START1 = 0x02, START2 = 0x04, MONETA = 0x08;
const uint8_t PAUSA = 0x40, RESET_GIOCO = 0x80;

bool avviato = false;
bool d8Libero = false;
bool inviate = false;
bool provaOk = false;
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

// ---------------------------------------------------------------
// Invio alla FPGA: "ARKR", 183808 byte, somma a 16 bit (circa 2 secondi).
//   49152  programma dello Z80 (ic16 e' usata solo per meta')
//  131072  grafica ruotata
//    2048  68705
//    1536  colori
// ---------------------------------------------------------------
uint16_t somma;

void manda(const uint8_t *dati, unsigned int n) {
  for (unsigned int i = 0; i < n; i++) somma += dati[i];
  Serial1.write(dati, n);
}

void mandaZeri(unsigned long n) {
  static const uint8_t zeri[64] = { 0 };
  while (n > 0) {
    unsigned int k = min(n, (unsigned long)sizeof(zeri));
    manda(zeri, k);
    n -= k;
  }
}

bool chiudiInvio(bool buone) {
  if (!buone) somma++;             // la FPGA deve rifiutarle
  Serial1.write(somma & 0xFF);
  Serial1.write(somma >> 8);
  Serial1.flush();
  delay(50);
  return buone && digitalRead(PIN_ROM_OK);
}

uint8_t blocco[3][512];

// legge n byte, o riempie di zeri e segnala l'errore
bool leggi(File &f, uint8_t *dati, unsigned int n) {
  int letti = f ? f.read(dati, n) : 0;
  if (letti == (int)n) return true;
  memset(dati, 0, n);
  return false;
}

bool mandaFile(int quale, unsigned long n) {
  File f = SD.open(ROM[quale].nome);
  bool bene = true;
  while (n > 0) {
    unsigned int k = min(n, 512UL);
    bene &= leggi(f, blocco[0], k);
    manda(blocco[0], k);
    n -= k;
  }
  if (f) f.close();
  return bene;
}

// Il monitor del cabinato era ruotato: ogni riga sulla TV e' una colonna
// dei caratteri. Qui si girano, cosi' la FPGA legge 8 pixel per volta.
bool mandaGrafica() {
  File f[3];
  bool bene = true;
  for (int p = 0; p < 3; p++) f[p] = SD.open(ROM[IC64 + p].nome);
  for (int parte = 0; parte < 64; parte++) {
    for (int p = 0; p < 3; p++) bene &= leggi(f[p], blocco[p], 512);
    for (int c = 0; c < 512; c += 8) {
      uint8_t girato[32];
      for (int x = 0; x < 8; x++) {
        for (int p = 0; p < 3; p++) {
          uint8_t v = 0;
          for (int y = 0; y < 8; y++) v |= ((blocco[p][c + y] >> (7 - x)) & 1) << y;
          girato[x * 4 + p] = v;
        }
        girato[x * 4 + 3] = 0;
      }
      manda(girato, sizeof(girato));
    }
  }
  for (int p = 0; p < 3; p++) if (f[p]) f[p].close();
  return bene;
}

bool inviaRom() {
  if (!controllaRom()) return false;

  somma = 0;
  Serial1.print("ARKR");
  // si completa sempre l'invio, cosi' la FPGA non resta a meta'
  bool lette = mandaFile(IC17, 32768);
  lette &= mandaFile(IC16, 16384);
  lette &= mandaGrafica();
  lette &= mandaFile(IC14, 2048);
  for (int i = IC24; i <= IC22; i++) lette &= mandaFile(i, 512);
  bool accettate = chiudiInvio(lette);

  statoRom = !lette ? "errore di lettura della microSD"
           : !accettate ? "la FPGA non le ha accettate" : "OK";
  return accettate;
}

bool inviaProva() {
  static const uint8_t vettori[8] = { 1, 0, 1, 0, 1, 0, 1, 0 };
  somma = 0;
  Serial1.print("ARKR");
  manda(PROVA_PROGRAMMA, sizeof(PROVA_PROGRAMMA));
  mandaZeri(49152 - sizeof(PROVA_PROGRAMMA));
  manda(PROVA_GRAFICA, sizeof(PROVA_GRAFICA));
  mandaZeri(131072 - sizeof(PROVA_GRAFICA));
  mandaZeri(0x100);
  manda(PROVA_MCU, sizeof(PROVA_MCU));
  mandaZeri(0x7F8 - 0x100 - sizeof(PROVA_MCU));
  manda(vettori, sizeof(vettori));
  for (int c = 0; c < 3; c++)
    for (int i = 0; i < 4; i++) manda(PROVA_COLORI + c * 128, 128);
  return chiudiInvio(true);
}

// ---------------------------------------------------------------
// Comandi: $AA, manopola, tasti, controllo.
// La manopola e' un contatore che gira: conta quanto cambia, non dove sta
// ---------------------------------------------------------------
float manopola = 0;

void invia(uint8_t tasti) {
  static uint8_t posPrima = 0, tastiPrima = 0;
  static unsigned long quando = 0;
  uint8_t pos = (uint8_t)(long)floorf(manopola);
  bool uguali = pos == posPrima && tasti == tastiPrima;
  // gli stati uguali si ripetono ogni tanto, se un byte si perdesse
  if (millis() - quando < (uguali ? 100UL : 4UL)) return;
  uint8_t m[4] = { 0xAA, pos, tasti, (uint8_t)(pos ^ tasti ^ 0x55) };
  Serial1.write(m, sizeof(m));
  posPrima = pos;
  tastiPrima = tasti;
  quando = millis();
}

// sposta la manopola alla velocita' indicata, in passi al secondo
void gira(float velocita) {
  static unsigned long prima = micros();
  unsigned long ora = micros();
  float t = (ora - prima) * 1e-6f;
  prima = ora;
  if (t > 0.05f) t = 0.05f;
  manopola += velocita * t;
  // si resta in un intervallo dove i decimali sono precisi
  if (manopola >= 4096) manopola -= 4096;
  if (manopola < 0) manopola += 4096;
}

bool pausa = false;

#if COMANDI_USB

USBHost usb;

uint8_t tastiTastiera = 0;
int versoTastiera = 0;

class Lettore : public HIDReportParser {
public:
  void Parse(HID *hid, uint32_t isRptId, uint32_t len, uint8_t *buf) {
    static bool pPrima = false;
    if (len < 8 || buf[2] == 1) return;      // troppi tasti insieme
    uint8_t t = (buf[0] & 0x11) ? FUOCO : 0;               // Ctrl
    int verso = 0;
    bool p = false;
    for (int i = 2; i < 8; i++) {
      switch (buf[i]) {
        case 0x50: verso--; break;
        case 0x4F: verso++; break;
        case 0x2C: t |= FUOCO; break;                      // spazio
        case 0x22: case 0x5D: t |= MONETA; break;          // 5
        case 0x1E: case 0x59: t |= START1; break;          // 1
        case 0x1F: case 0x5A: t |= START2; break;          // 2
        case 0x45: t |= RESET_GIOCO; break;                // F12
        case 0x13: p = true; break;                        // P
      }
    }
    if (p && !pPrima) pausa = !pausa;
    pPrima = p;
    tastiTastiera = t;
    versoTastiera = verso;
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
  static bool toccava = false;
  static int xPrima = 0;

  usb.Task();
  uint8_t tasti = tastiTastiera;
  float velocita = versoTastiera * PASSI_FRECCE;

  if (PS4.connected()) {
    // levetta: vicino al centro e' piu' precisa
    float x = (PS4.getAnalogHat(LeftHatX) - 127.5f) / 127.5f;
    if (fabsf(x) > 0.12f) velocita += x * fabsf(x) * PASSI_LEVETTA;
    if (PS4.getButtonPress(LEFT)) velocita -= PASSI_FRECCE;
    if (PS4.getButtonPress(RIGHT)) velocita += PASSI_FRECCE;

    // touchpad: la barra segue il dito
    bool tocca = PS4.isTouching(0);
    if (tocca) {
      int xDito = PS4.getX(0);
      if (toccava) manopola += (xDito - xPrima) * PASSI_TOUCHPAD;
      xPrima = xDito;
    }
    toccava = tocca;

    if (PS4.getButtonPress(CROSS) || PS4.getButtonPress(SQUARE) ||
        PS4.getButtonPress(R1) || PS4.getButtonPress(TOUCHPAD)) tasti |= FUOCO;
    if (PS4.getButtonPress(SHARE)) tasti |= MONETA;
    if (PS4.getButtonPress(OPTIONS)) tasti |= START1;
    if (PS4.getButtonPress(TRIANGLE)) tasti |= START2;
    if (PS4.getButtonClick(PS)) pausa = !pausa;
  } else {
    toccava = false;
  }

  gira(velocita);
  invia(tasti | (pausa ? PAUSA : 0));
}

#else  // monitor seriale

void leggiComandi() {
  static uint8_t tasti = 0;
  static int verso = 0;
  static unsigned long fine = 0;
  if (Serial.available()) {
    tasti = 0;
    verso = 0;
    switch (Serial.read()) {
      case 'a': verso = -1; break;
      case 'd': verso = 1; break;
      case ' ': tasti = FUOCO; break;
      case '5': tasti = MONETA; break;
      case '1': tasti = START1; break;
      case '2': tasti = START2; break;
      case 'r': tasti = RESET_GIOCO; break;
      case 'p': pausa = !pausa; break;
      default: return;
    }
    fine = millis() + 200;
  }
  if ((long)(millis() - fine) >= 0) {
    tasti = 0;
    verso = 0;
  }
  gira(verso * PASSI_FRECCE);
  invia(tasti | (pausa ? PAUSA : 0));
}

#endif

// solo con il monitor seriale: a che punto e' arrivato lo sketch
void fase(const char *testo) {
#if !COMANDI_USB
  Serial.println(testo);
  Serial.flush();
#endif
}

void setup() {
  pinMode(PIN_ROM_OK, INPUT);
  pinMode(LED_BUILTIN, OUTPUT);
  pinMode(PIN_FLASH_CS, OUTPUT);
  digitalWrite(PIN_FLASH_CS, HIGH);
  digitalWrite(LED_BUILTIN, HIGH);         // acceso durante la preparazione

#if !COMANDI_USB
  Serial.begin(115200);
  while (!Serial && millis() < 8000) ;     // il tempo di aprire il monitor
#endif
  fase("1 sketch partito");
  Serial1.begin(1000000);  // verso la FPGA (D14)
  // la FPGA non risponde mai: senza resistenza il piedino di ricezione
  // (D13) resta sospeso e raccoglie disturbi
  PORT->Group[g_APinDescription[13].ulPort].OUTSET.reg = 1ul << g_APinDescription[13].ulPin;
  PORT->Group[g_APinDescription[13].ulPort].PINCFG[g_APinDescription[13].ulPin].bit.PULLEN = 1;
  enableFpgaClock();
  avviato = avviaProgetto();
  fase(avviato ? "2 FPGA avviata" : "2 la FPGA non risponde");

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
  fase(statoRom.c_str());
  if (avviato && !inviate) {
    provaOk = inviaProva();
    fase(provaOk ? "3 schermata di prova accettata" : "3 schermata di prova rifiutata");
  }

#if COMANDI_USB
  usb.Init();
  tastiera.SetReportParser(0, &lettore);
#endif
  fase("4 pronto");
}

void loop() {
  leggiComandi();

  // LED: fisso = ROM caricate, lento = schermata di prova,
  // veloce = la FPGA non risponde
  if (inviate) digitalWrite(LED_BUILTIN, HIGH);
  else digitalWrite(LED_BUILTIN, (millis() / (avviato && provaOk ? 1000 : 100)) % 2);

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
