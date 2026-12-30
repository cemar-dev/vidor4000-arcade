// Carica il bitstream, legge le ROM di 1942 dalla microSD della MKR MEM
// Shield (cartella /arcade/1942), le invia alla FPGA e poi passa i comandi.
// Senza ROM sul televisore restano le barre colorate.
//
//   COMANDI_USB 1  controller PS4 o tastiera USB collegati alla Vidor con un
//                  cavo a Y alimentato. Serve la libreria "USB Host Library
//                  SAMD". Il monitor seriale non c'e'. Per ricaricare lo
//                  sketch premere due volte il tasto reset della scheda.
//                      PS4: frecce o levetta sinistra, X, quadrato o R1 =
//                           fuoco, cerchio o L1 = capriola, Share = moneta,
//                           Options = 1 giocatore, Triangolo = 2 giocatori,
//                           tasto PS = pausa
//                      Tastiera: frecce, spazio = fuoco, Alt = capriola,
//                           5 = moneta, 1 e 2 = giocatori, P = pausa,
//                           F12 = reset
//   COMANDI_USB 0  monitor seriale (115200): mostra lo stato delle ROM.
//                  Comandi: w a s d = direzioni, spazio = fuoco,
//                  c = capriola, 5, 1, 2, p, r = reset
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
  unsigned long dimensione;
};

const Rom ROM[] = {
  { "/arcade/1942/srb-03.m3", 16384 },    // programma
  { "/arcade/1942/srb-04.m4", 16384 },
  { "/arcade/1942/srb-05.m5", 16384 },    // banchi
  { "/arcade/1942/srb-06.m6", 8192 },
  { "/arcade/1942/srb-07.m7", 16384 },
  { "/arcade/1942/sr-08.a1", 8192 },      // sfondo
  { "/arcade/1942/sr-09.a2", 8192 },
  { "/arcade/1942/sr-10.a3", 8192 },
  { "/arcade/1942/sr-11.a4", 8192 },
  { "/arcade/1942/sr-12.a5", 8192 },
  { "/arcade/1942/sr-13.a6", 8192 },
  { "/arcade/1942/sr-14.l1", 16384 },     // sprite
  { "/arcade/1942/sr-15.l2", 16384 },
  { "/arcade/1942/sr-16.n1", 16384 },
  { "/arcade/1942/sr-17.n2", 16384 },
  { "/arcade/1942/sr-02.f2", 8192 },      // caratteri
  { "/arcade/1942/sr-01.c11", 16384 },    // programma del suono
  { "/arcade/1942/sb-5.e8", 256 },        // rosso
  { "/arcade/1942/sb-6.e9", 256 },        // verde
  { "/arcade/1942/sb-7.e10", 256 },       // blu
  { "/arcade/1942/sb-0.f1", 256 },        // tabelle dei colori
  { "/arcade/1942/sb-4.d6", 256 },
  { "/arcade/1942/sb-8.k3", 256 },
  { "/arcade/1942/sb-1.k6", 256 },        // righe degli interrupt
};
// le stesse, per numero
enum { R_M3, R_M4, R_M5, R_M6, R_M7, R_A1, R_A2, R_A3, R_A4, R_A5, R_A6,
       R_L1, R_L2, R_N1, R_N2, R_F2, R_C11, R_E8, R_E9, R_E10, R_F1, R_D6,
       R_K3, R_K6 };

// leva
const uint8_t DESTRA = 0x01, SINISTRA = 0x02, GIU = 0x04, SU = 0x08;
const uint8_t FUOCO = 0x10, CAPRIOLA = 0x20;
// tasti
const uint8_t START1 = 0x01, START2 = 0x02, MONETA = 0x04;
const uint8_t PAUSA = 0x40, RESET_GIOCO = 0x80;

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

// ---------------------------------------------------------------
// Invio alla FPGA: "C42R", 247552 byte, somma a 16 bit (circa 3 secondi).
//   81920  programma (il secondo banco e' pieno a meta')
//  147456  grafica ruotata: sfondo, sprite, caratteri
//   16384  programma del suono
//    1792  colori, tabelle, righe degli interrupt
// ---------------------------------------------------------------
uint16_t somma;

void manda(const uint8_t *dati, unsigned int n) {
  for (unsigned int i = 0; i < n; i++) somma += dati[i];
  Serial1.write(dati, n);
}

void riempi(unsigned long n) {
  uint8_t vuoto[64];
  memset(vuoto, 0xFF, sizeof(vuoto));
  while (n > 0) {
    unsigned int k = min(n, (unsigned long)sizeof(vuoto));
    manda(vuoto, k);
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
// dei disegni. Qui si girano, cosi' la FPGA legge 8 pixel per volta: per ogni
// colonna, ogni 8 righe, un byte per piano (il primo e' il meno importante).
// girato[] si riempie una colonna alla volta e parte quando e' piena
uint8_t girato[4];

void punto(int y, uint8_t pixel) {
  for (int p = 0; p < 4; p++) {
    girato[p] >>= 1;                       // la riga 0 finisce nel bit 0
    if (pixel & (1 << p)) girato[p] |= 0x80;
  }
  if ((y & 7) == 7) manda(girato, sizeof(girato));
}

// sfondo: 512 disegni da 16 x 16, tre piani in tre coppie di file
bool mandaSfondo() {
  bool bene = true;
  for (int meta = 0; meta < 2; meta++) {
    File f[3] = { SD.open(ROM[R_A1 + meta].nome), SD.open(ROM[R_A3 + meta].nome),
                  SD.open(ROM[R_A5 + meta].nome) };
    for (int parte = 0; parte < 16; parte++) {
      for (int p = 0; p < 3; p++) bene &= leggi(f[p], blocco[p], 512);
      for (int c = 0; c < 512; c += 32)
        for (int x = 0; x < 16; x++)
          for (int y = 0; y < 16; y++) {
            int a = c + y + (x >= 8 ? 16 : 0), s = 7 - (x & 7);
            punto(y, ((blocco[0][a] >> s) & 1) << 2 |
                     ((blocco[1][a] >> s) & 1) << 1 |
                     ((blocco[2][a] >> s) & 1));
          }
    }
    for (int p = 0; p < 3; p++) if (f[p]) f[p].close();
  }
  return bene;
}

// sprite: 512 disegni da 16 x 16, quattro piani
bool mandaSprite() {
  bool bene = true;
  for (int meta = 0; meta < 2; meta++) {
    File f[2] = { SD.open(ROM[R_L1 + meta].nome), SD.open(ROM[R_N1 + meta].nome) };
    for (int parte = 0; parte < 32; parte++) {
      for (int p = 0; p < 2; p++) bene &= leggi(f[p], blocco[p], 512);
      for (int c = 0; c < 512; c += 64)
        for (int x = 0; x < 16; x++)
          for (int y = 0; y < 16; y++) {
            int a = c + y * 2 + ((x >> 2) & 1) + (x >= 8 ? 32 : 0), n = x & 3;
            uint8_t b = blocco[0][a], d = blocco[1][a];
            punto(y, ((d >> (3 - n)) & 1) << 3 | ((d >> (7 - n)) & 1) << 2 |
                     ((b >> (3 - n)) & 1) << 1 | ((b >> (7 - n)) & 1));
          }
    }
    for (int p = 0; p < 2; p++) if (f[p]) f[p].close();
  }
  return bene;
}

// caratteri: 512 disegni da 8 x 8, due piani
bool mandaCaratteri() {
  bool bene = true;
  File f = SD.open(ROM[R_F2].nome);
  for (int parte = 0; parte < 16; parte++) {
    bene &= leggi(f, blocco[0], 512);
    for (int c = 0; c < 512; c += 16)
      for (int x = 0; x < 8; x++)
        for (int y = 0; y < 8; y++) {
          uint8_t b = blocco[0][c + y * 2 + (x >> 2)];
          int n = x & 3;
          punto(y, ((b >> (3 - n)) & 1) << 1 | ((b >> (7 - n)) & 1));
        }
  }
  if (f) f.close();
  return bene;
}

bool inviaRom() {
  if (!controllaRom()) return false;

  somma = 0;
  Serial1.print("C42R");
  // si completa sempre l'invio, cosi' la FPGA non resta a meta'
  bool lette = mandaFile(R_M3, 16384);
  lette &= mandaFile(R_M4, 16384);
  lette &= mandaFile(R_M5, 16384);
  lette &= mandaFile(R_M6, 8192);
  riempi(8192);
  lette &= mandaFile(R_M7, 16384);
  lette &= mandaSfondo();
  lette &= mandaSprite();
  lette &= mandaCaratteri();
  lette &= mandaFile(R_C11, 16384);
  for (int i = R_E8; i <= R_K6; i++) lette &= mandaFile(i, 256);
  bool accettate = chiudiInvio(lette);

  statoRom = !lette ? "errore di lettura della microSD"
           : !accettate ? "la FPGA non le ha accettate" : "OK";
  return accettate;
}

// ---------------------------------------------------------------
// Comandi: $AA, leva, tasti, controllo
// ---------------------------------------------------------------
void invia(uint8_t leva, uint8_t tasti) {
  static uint8_t levaPrima = 0, tastiPrima = 0;
  static unsigned long quando = 0;
  bool uguali = leva == levaPrima && tasti == tastiPrima;
  // gli stati uguali si ripetono ogni tanto, se un byte si perdesse
  if (millis() - quando < (uguali ? 100UL : 4UL)) return;
  uint8_t m[4] = { 0xAA, leva, tasti, (uint8_t)(leva ^ tasti ^ 0x55) };
  Serial1.write(m, sizeof(m));
  levaPrima = leva;
  tastiPrima = tasti;
  quando = millis();
}

bool pausa = false;

#if COMANDI_USB

USBHost usb;

uint8_t tastiTastiera = 0, levaTastiera = 0;

class Lettore : public HIDReportParser {
public:
  void Parse(HID *hid, uint32_t isRptId, uint32_t len, uint8_t *buf) {
    static bool pPrima = false;
    if (len < 8 || buf[2] == 1) return;      // troppi tasti insieme
    uint8_t t = 0, leva = 0;
    if (buf[0] & 0x11) leva |= FUOCO;                      // Ctrl
    if (buf[0] & 0x44) leva |= CAPRIOLA;                   // Alt
    bool p = false;
    for (int i = 2; i < 8; i++) {
      switch (buf[i]) {
        case 0x52: leva |= SU; break;
        case 0x51: leva |= GIU; break;
        case 0x50: leva |= SINISTRA; break;
        case 0x4F: leva |= DESTRA; break;
        case 0x2C: leva |= FUOCO; break;                   // spazio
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
    levaTastiera = leva;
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
  uint8_t tasti = tastiTastiera, leva = levaTastiera;

  if (PS4.connected()) {
    int x = PS4.getAnalogHat(LeftHatX) - 128;
    int y = PS4.getAnalogHat(LeftHatY) - 128;
    // otto direzioni: in diagonale contano tutti e due gli assi
    if (abs(x) > 50 && abs(x) * 2 > abs(y)) leva |= x < 0 ? SINISTRA : DESTRA;
    if (abs(y) > 50 && abs(y) * 2 > abs(x)) leva |= y < 0 ? SU : GIU;
    if (PS4.getButtonPress(UP)) leva |= SU;
    if (PS4.getButtonPress(DOWN)) leva |= GIU;
    if (PS4.getButtonPress(LEFT)) leva |= SINISTRA;
    if (PS4.getButtonPress(RIGHT)) leva |= DESTRA;
    if (PS4.getButtonPress(CROSS) || PS4.getButtonPress(SQUARE) ||
        PS4.getButtonPress(R1)) leva |= FUOCO;
    if (PS4.getButtonPress(CIRCLE) || PS4.getButtonPress(L1)) leva |= CAPRIOLA;
    if (PS4.getButtonPress(SHARE)) tasti |= MONETA;
    if (PS4.getButtonPress(OPTIONS)) tasti |= START1;
    if (PS4.getButtonPress(TRIANGLE)) tasti |= START2;
    if (PS4.getButtonClick(PS)) pausa = !pausa;
  }

  invia(leva, tasti | (pausa ? PAUSA : 0));
}

#else  // monitor seriale

void leggiComandi() {
  static uint8_t leva = 0, tasti = 0;
  static unsigned long fine = 0;
  if (Serial.available()) {
    leva = tasti = 0;
    switch (Serial.read()) {
      case 'w': leva = SU; break;
      case 's': leva = GIU; break;
      case 'a': leva = SINISTRA; break;
      case 'd': leva = DESTRA; break;
      case ' ': leva = FUOCO; break;
      case 'c': leva = CAPRIOLA; break;
      case '5': tasti = MONETA; break;
      case '1': tasti = START1; break;
      case '2': tasti = START2; break;
      case 'r': tasti = RESET_GIOCO; break;
      case 'p': pausa = !pausa; break;
      default: return;
    }
    fine = millis() + 200;
  }
  if ((long)(millis() - fine) >= 0) leva = tasti = 0;
  invia(leva, tasti | (pausa ? PAUSA : 0));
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
#if COMANDI_USB
  usb.Init();
  tastiera.SetReportParser(0, &lettore);
#endif
  fase("3 pronto");
}

void loop() {
  leggiComandi();

  // LED: fisso = ROM caricate, lento = ROM mancanti,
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
