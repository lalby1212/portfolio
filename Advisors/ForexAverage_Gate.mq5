//+------------------------------------------------------------------+
//|                                            ForexAverage_Gate.mq5 |
//|  Outil de prise de décision : la plus forte contre la plus faible |
//|  Valide la paire du graphique (1x1 / 1x2 / 2x1 seulement) avant ordre.|
//|  L'EA ne décide JAMAIS d'entrer seul : il valide ou refuse.       |
//+------------------------------------------------------------------+
#property copyright "Forex Average LLC"
#property version   "1.38"
#property description "ForexAverage Gate : duels des 8 devises en direct, validation 1x1 / 1x2 / 2x1,"
#property description "boutons ACHAT / VENTE avec lot au % de risque et stop obligatoire."
#property description "Démo d'abord. Trading désactivé par défaut. Pas un conseil financier."

#include <Trade\Trade.mqh>
#include <ForexAverage_Levels.mqh>   // v1.32 : niveaux communs (zones vertes)

//==================================================================
//  PARAMÈTRES
//==================================================================
enum ENUM_REF_CLOCK
  {
   REF_BENIN  = 0,   // Heure du Bénin (UTC+1)
   REF_SERVER = 1    // Heure du serveur du courtier
  };

enum ENUM_SRV_OFFSET
  {
   SRV_EET_US = 0,   // Serveur GMT+2 l'hiver, GMT+3 l'été (cas de la plupart des courtiers)
   SRV_MANUAL = 1,   // Décalage fixe saisi ci-dessous
   SRV_PC     = 2    // Calcul avec l'horloge du PC (ancienne méthode, sensible à l'horloge)
  };

input group "=== Référence des duels ==="
enum ENUM_REF_MODE
  {
   REF_COURTIER,  // Ouverture du jour du courtier (automatique)
   REF_HORLOGE    // Heure fixe (reglages ci-dessous)
  };
input ENUM_REF_MODE  InpRefMode      = REF_COURTIER; // Référence des calculs
input ENUM_REF_CLOCK InpRefClock     = REF_BENIN; // Horloge de l'heure de référence (mode heure fixe)
input int            InpRefHour      = 23;        // Heure de référence (mode heure fixe)
input int            InpTradeFromH   = 2;         // Pas de trade avant cette heure (Bénin ; 0 = toujours)
input string         InpSymbolPrefix = "";        // Préfixe des symboles du courtier
input string         InpSymbolSuffix = "";        // Suffixe des symboles (vide = détection auto)
input int            InpMaxStaleSec  = 30;        // Âge maximum d'un tick (secondes)
input ENUM_SRV_OFFSET InpSrvOffset = SRV_EET_US; // Décalage GMT du serveur du courtier
input int            InpSrvGmtHours  = 2;         // Décalage fixe en heures (si « manuel »)

input group "=== Risque et ordres ==="
input double InpRiskPercent     = 0.5;       // Risque par trade (% de la balance)
input int    InpDeviationPoints = 20;        // Déviation maximale (points)
input long   InpMagic           = 20261114;  // Magic number de l'EA

input group "=== Ordres limite sur les niveaux clés ==="
input bool   InpLimitOrders   = false; // Les boutons placent un ordre LIMITE sur le niveau clé (false = ordre au marché, après ta lecture)
input double InpLimitMinAtr   = 0.3;   // Le niveau doit être à au moins (ATR M15) du prix
input double InpLimitStopAtr  = 1.5;   // Stop automatique : (ATR M15) au-delà du niveau, si pas de SL saisi
input bool   InpConvertManual = false; // Convertir aussi tes ordres manuels (en attente : sans frais ; au marché : fermé puis converti)
input bool   InpLimitConfOnly = false; // Placer seulement sur un niveau qui a une confluence (ou s'il y a divergence)
input double InpTenueConfAtr  = 0.3;   // Tenue du niveau : confluence = autre niveau / MM50 à moins de (ATR M15)

input group "=== Alertes sur les niveaux clés (v1.25) ==="
input bool   InpLevelAlerts   = true;  // Alerte quand une paire de la grille revient sur son niveau clé
input double InpLevelArriveAtr = 0.3;  // « Arrivé » : prix à moins de (ATR M15) du niveau
input double InpLevelAwayAtr  = 1.0;   // Réarmer l'alerte quand le prix s'en est éloigné de (ATR M15)
input int    InpFamilyBars    = 12;    // Famille : mouvement des sœurs sur les N dernières bougies M5 (12 = 1 h)

input group "=== Règles ==="
input bool   InpAllowTrading      = false;   // Trading autorisé (false = mode lecture)
input bool   InpRiskMode          = false;   // v1.36 : barrières remises par défaut (mois de discipline) · v1.35 : MODE GESTION DU RISQUE — aucun blocage (grille, duel, zone, heures, étirement, une par devise, GARDE) : le Gate calcule le lot, pose SL/TP et confirme
input bool   InpDuelMode          = true;    // v1.38 : MODE DUEL · seule barrière = le duel (jour ou session) · marché ou en attente · risque plafonné
input double InpMaxTotalRisk      = 1.0;     // v1.38 : risque TOTAL maximum ouvert (% de la balance, toutes positions et ordres en attente ; 0 = pas de plafond)
input bool   InpRequireDuelTenu   = true;    // Exiger le duel tenu (forte >= 6/7, faible <= 1/7)
input bool   InpDuelDevises       = true;    // v1.32 : duel et classement lus dans Devises (le même moteur partout)
input bool   InpAllow2x2          = false;   // Autoriser aussi le 2x2 (v1.32 : désactivé, grille 1x1 · 1x2 · 2x1)
input bool   InpRequireAlignment  = false;   // Exiger l'alignement 4 UT (pas encore branché)
input bool   InpAcceptSession     = true;    // v1.37 : accepter aussi la grille du DUEL DE SESSION (Devises 1.12, onglet SESSION)
input bool   InpCloseNonValidated = true;    // GARDE : fermer à l'ouverture les positions contraires au duel
input bool   InpGardePopup        = true;    // GARDE : fenêtre d'alerte avec son
input bool   InpGardeAlertOnly    = false;   // GARDE : prévenir seulement, ne rien fermer (essai)
input bool   InpGardeHours        = true;    // GARDE : fermer aussi les positions ouvertes hors des heures (23h – 02h Bénin)
input double InpSpreadWarnPips    = 2.0;     // Spread affiché en ambre au-dessus de (pips)

input group "=== Entrée par zone verte (v1.32) ==="
input bool   InpEntOn         = true;   // Module d'entrée par zone verte (duel de Devises)
input bool   InpZoneOnly      = true;   // v1.33 : ACHAT / VENTE seulement si l'entrée est dans une zone verte (prix tapé dans « Entrée », vide = prix actuel)
input bool   InpEntChartClick = false;  // v1.33 : clic sur le graphique pour préparer l'ordre (désactivé : tu tapes le prix)
input int    InpEntToHour     = 21;     // Pas d'entrée à partir de (heure du Bénin) ; début = « Pas de trade avant »
input bool   InpEntNoStretch  = true;   // Refuser si le prix est déjà à plus de 1 ADR de l'ouverture
input bool   InpEntOnePerCcy  = true;   // Une seule position ou ordre par devise
input int    InpEntLimitHours = 3;      // Ordre limite annulé après (heures ; 0 = jamais)
input bool   InpEntConfirm    = false;  // Demander une confirmation avant d'envoyer
input int    InpEntX          = 20;     // Panneau d'entrée : X (depuis la gauche)
input int    InpEntY          = 40;     // Panneau d'entrée : Y (depuis le BAS)
input double InpEZHalf        = 0.3;    // Zones (si l'Analyste ne les affiche pas) : demi-largeur (ATR M15)
input bool   InpEZPivots      = true;   // Zones : pivots
input bool   InpEZVeille      = true;   // Zones : H veille, B veille
input bool   InpEZOuvSem      = true;   // Zones : ouverture de la semaine
input bool   InpEZOuvMois     = true;   // Zones : ouverture du mois
input bool   InpEZWeek        = true;   // Zones : PWH, PWL
input bool   InpEZOuvJour     = false;  // Zones : ouverture du jour
input bool   InpEZMonth       = false;  // Zones : PMH, PML, clôture du mois

input group "=== Revue du trade (v1.36) ==="
input bool   InpRevOn         = true;   // Revue du trade : après l'ouverture, case + émotion, puis PLAN / DOUTE / ERREUR
input bool   InpFreezeSL      = true;   // Stop gelé : un stop ne peut que se rapprocher (le Gate remet un stop reculé ou enlevé)
input int    InpRevFirstMin   = 15;     // Première question « toujours d'accord ? » après N minutes
input int    InpRevRiskMin    = 5;      // … après N minutes si « hors plan », « peur de rater » ou « revanche »
input bool   InpRevSound      = true;   // Son quand la Revue pose une question
input bool   InpRevPush       = true;   // Notification sur le téléphone quand la Revue pose une question
input bool   InpRevLog        = true;   // Journal des revues (MQL5/Files/FA_Revue.csv)
input int    InpRevX          = 0;      // Décalage horizontal du panneau Revue (pixels, + vers la droite)
input int    InpRevY          = 0;      // Décalage vertical du panneau Revue (pixels, + vers le bas)

input group "=== Panneau ==="
input ENUM_BASE_CORNER InpPanelCorner  = CORNER_RIGHT_UPPER; // Coin de la position par défaut
input int    InpPanelStartX  = -1;    // Position X de départ en pixels (-1 = automatique)
input int    InpPanelStartY  = -1;    // Position Y de départ en pixels (-1 = automatique)
input bool   InpPanelLocked  = false; // Verrouiller la position du panneau
input bool   InpHorizontal   = true;  // Format compact en bande (classement | verdict, boutons, lot, SL / TP) (à poser en bas de l'écran) ; bouton H / V
input int    InpPanelScale   = 100;   // Taille du panneau en % (80 à 150)
input bool   InpShiftChart   = true;  // Décaler le graphique pour dégager les bougies
input bool   InpShowLiveCalc = true;  // Démarrer avec le calcul visible (false = réduit)
input bool   InpSafeSymbols  = true;  // Symboles simples (OK / X / !) : à garder si ✓ ✗ ⚠ s'affichent en carrés

input group "=== Journal ==="
input bool   InpLogCSV  = true;                             // Écrire le journal CSV
input string InpLogFile = "ForexAverage_Gate_journal.csv";  // Fichier (dossier MQL5/Files)

//==================================================================
//  DESIGN : couleurs, polices, dimensions (maquette variante A)
//  Tout le style est ici : on peut le changer sans toucher au moteur.
//==================================================================
#define C_BG         C'0x0F,0x13,0x1A'   // fond du panneau
#define C_HEAD       C'0x15,0x1A,0x22'   // en-tête
#define C_HEAD_DRAG  C'0x1E,0x27,0x33'   // en-tête pendant le déplacement
#define C_LINE       C'0x26,0x2D,0x38'   // séparateurs
#define C_LINE_DRAG  C'0x4A,0x5A,0x70'   // trait sous l'en-tête pendant le déplacement
#define C_CTL        C'0x2F,0x37,0x44'   // bordures
#define C_FRAME_DRAG C'0x5B,0x6B,0x82'   // bordure pendant le déplacement
#define C_T1         C'0xE8,0xEC,0xF2'   // texte principal
#define C_T2         C'0x9A,0xA4,0xB2'   // texte secondaire
#define C_T3         C'0x7A,0x84,0x94'   // titres de section, pied
#define C_SUB        C'0xC9,0xD0,0xDA'   // sous-ligne du verdict
#define C_BULL       C'0x22,0xC3,0x8E'   // haussier
#define C_BULL_BG    C'0x0F,0x2E,0x24'
#define C_BULL_INK   C'0x03,0x14,0x0D'
#define C_BEAR       C'0xFF,0x5C,0x5C'   // baissier
#define C_BEAR_TXT   C'0xFF,0x6B,0x6B'
#define C_BEAR_BG    C'0x3A,0x15,0x17'
#define C_BEAR2_BG   C'0x24,0x15,0x1A'
#define C_BEAR_INK   C'0x1A,0x04,0x04'
#define C_WARN       C'0xF2,0xB3,0x3D'   // alerte
#define C_WARN_BG    C'0x3A,0x2C,0x0E'
#define C_OFF        C'0x16,0x1B,0x23'   // bouton désactivé
#define C_OFF_INK    C'0x5F,0x69,0x79'
#define C_NOTE       C'0xC9,0xA8,0x6A'   // raison sous bouton grisé
#define C_EDIT_BG    C'0x0B,0x0E,0x13'   // champs SL / TP
#define C_READ_BG    C'0x1A,0x20,0x2A'   // verdict mode lecture
#define C_READ_LINE  C'0x3A,0x43,0x52'
#define C_GRIP_OFF   C'0x3A,0x43,0x52'   // poignée verrouillée

#define FONT_TXT   "Segoe UI"
#define FONT_BOLD  "Segoe UI Semibold"
#define FONT_NUM   "Consolas"
#define FONT_NUMB  "Consolas Bold"
#define FONT_SYM   "Segoe UI Symbol"

#define PW        360      // largeur du panneau (px de la maquette)
#define ROW_Y0    59       // haut de la 1re ligne du classement
#define ROW_H     14       // hauteur d'une ligne du classement
#define BAR_HALF  28       // demi-largeur de barre = BAR_FULL %
#define BAR_FULL  0.50
#define PFX       "FAG_"   // préfixe de tous les objets du panneau

//==================================================================
//  DONNÉES DU MOTEUR
//==================================================================
string CCY[8] = {"EUR","GBP","AUD","NZD","USD","CAD","CHF","JPY"};
//==================================================================
//  PONT · ForexAverage Devises (lit ce que l'indicateur Devises publie ; s'il n'est pas lancé, rien ne change)
//==================================================================
bool   FadFresh() { return GlobalVariableCheck("FAD_time") && (TimeCurrent() - (datetime)GlobalVariableGet("FAD_time")) <= 180; }
double FadGet(const string c, const string k) { string n = "FAD_" + c + "_" + k; return GlobalVariableCheck(n) ? GlobalVariableGet(n) : 0; }
string FadLine(const string c)
  {
   string tf[4] = {"M5", "M15", "H1", "H4"};
   string f = "", m = "";
   for(int k = 0; k < 4; k++)
     {
      int v = (int)FadGet(c, "f" + tf[k]);
      f += (v > 0) ? "+" : (v < 0 ? "-" : "~");
      v = (int)FadGet(c, "m" + tf[k]);
      m += (v > 0) ? "+" : (v < 0 ? "-" : "~");
     }
   string s = c + " " + IntegerToString((int)FadGet(c, "wins")) + "/7 · force " + f + " · momentum " + m;
   if((int)FadGet(c, "camp") != 0)
      s += " · fin corr. H1 " + (FadGet(c, "fin") > 0 ? "OUI (60 %)" : "non") + " · retournement " + IntegerToString((int)FadGet(c, "risk")) + " %";
   else
      s += " · hors camp";
   return s;
  }
int FadLevel(const string c)       // 2 risque fort · 1 moyen · 0 rien · -1 fin de correction (continuation)
  {
   if((int)FadGet(c, "camp") == 0)
      return 0;
   int r = (int)FadGet(c, "risk");
   if(r >= 26)
      return 2;
   if(r >= 20)
      return 1;
   return (FadGet(c, "fin") > 0) ? -1 : 0;
  }


struct PairInfo
  {
   string   name;        // EURUSD
   string   sym;         // nom chez le courtier (préfixe + nom + suffixe)
   int      b;           // indice de la devise de base
   int      q;           // indice de la devise de cotation
   bool     exists;      // symbole trouvé chez le courtier
   bool     refOk;       // prix de référence chargé
   double   ref;         // prix à l'heure de référence
   bool     hasTick;
   double   bid;
   double   ask;
   double   pct;         // variation depuis la référence (%)
   int      age;         // âge du dernier tick (s)
   bool     fresh;
   double   sprPips;     // spread en pips (information)
  };

PairInfo g_p[28];
int      g_pi[8][8];          // indice de la paire pour deux devises

// --- Résultat du calcul (lu par le panneau) ---
bool     g_ready      = false;   // les 28 paires ont un prix et une référence
bool     g_dataOk     = false;   // g_ready + tous les ticks frais
int      g_validPairs = 0;       // paires fraîches sur 28
int      g_oldestAge  = 0;       // âge du plus vieux tick
bool     g_marketClosed = false;
string   g_dataLong   = "";      // explication longue (verdict)
string   g_dataShort  = "";      // explication courte (règle)
int      g_wins[8];
double   g_avg[8];
int      g_order[8];             // rang -> devise
bool     g_swapStrong = false;   // le duel direct a inversé les deux fortes
bool     g_swapWeak   = false;
datetime g_refTime    = 0;       // heure de référence (serveur)
datetime g_lastFresh  = 0;       // dernier calcul entièrement frais
double   g_calcMs     = 0;
bool     g_havePrev   = false;
int      g_prevRank[8];
int      g_arrow[8];             // +1 monte, -1 descend
ulong    g_arrowUntil[8];
ulong    g_flashUntil[8];

// --- Résultat de la validation d'une paire ---
enum ENUM_ALIGN { ALIGN_NOT_CHECKED = 0, ALIGN_OK = 1, ALIGN_KO = 2 };

struct GateEval
  {
   bool inPairs;    // la paire fait partie des 28
   int  pair;       // indice de la paire
   int  cas;        // 0 hors grille, 1 = 1x1, 2 = 1x2 (forte n°1 x faible n°2), 3 = 2x1 (forte n°2 x faible n°1), 4 = 2x2
   int  side;       // +1 achat attendu, -1 vente attendue, 0 sans objet
   int  strong;     // devise forte de la paire (n°1 ou n°2)
   int  weak;       // devise faible visée
   bool tenu;       // duel tenu pour cette paire
   bool dataOk;
   int  align;      // ENUM_ALIGN
   bool valid;      // toutes les règles hors « sens » et « trading »
   bool ses;        // v1.37 : validée par le duel de session (et non par le duel du jour)
  };

// v1.37 · DUEL DE SESSION publié par Devises 1.12 (FAD_S_<devise>_wins / _avg)
string SES_NAMES[3] = {"Tokyo", "Londres", "New York"};
bool SesRead(const string &names[], int &w[], double &a[], int &ord[])
  {
   if(!GlobalVariableCheck("FAD_S_cur") || !GlobalVariableCheck("FAD_beat"))
      return false;
   if(TimeLocal() - (datetime)(long)GlobalVariableGet("FAD_beat") > 120)
      return false;
   for(int c = 0; c < 8; c++)
     {
      string k = "FAD_S_" + names[c] + "_";
      if(!GlobalVariableCheck(k + "wins"))
         return false;
      w[c] = (int)GlobalVariableGet(k + "wins");
      a[c] = GlobalVariableGet(k + "avg");
      ord[c] = c;
     }
   for(int x = 0; x < 8; x++)
      for(int y = x + 1; y < 8; y++)
         if(w[ord[y]] > w[ord[x]] || (w[ord[y]] == w[ord[x]] && a[ord[y]] > a[ord[x]]))
           {
            int tt = ord[x];
            ord[x] = ord[y];
            ord[y] = tt;
           }
   return true;
  }

string SesName()
  {
   int s = GlobalVariableCheck("FAD_S_cur") ? (int)GlobalVariableGet("FAD_S_cur") : 0;
   return SES_NAMES[MathMax(0, MathMin(2, s))];
  }

// case de la paire b/q dans la grille de session : 0 hors grille, 1..4 ; st / wk = forte / faible ; tenu = duel net
int SesCase(const string &names[], const int b, const int q, int &st, int &wk, bool &tenu)
  {
   int w[8], ord[8];
   double a[8];
   st = -1;
   wk = -1;
   tenu = false;
   if(!SesRead(names, w, a, ord))
      return 0;
   int f1 = ord[0], f2 = ord[1], w1 = ord[7], w2 = ord[6], cs = 0;
   if((b == f1 && q == w1) || (b == w1 && q == f1))
     { cs = 1; st = f1; wk = w1; }
   else if((b == f1 && q == w2) || (b == w2 && q == f1))
     { cs = 2; st = f1; wk = w2; }
   else if((b == f2 && q == w1) || (b == w1 && q == f2))
     { cs = 3; st = f2; wk = w1; }
   else if(InpAllow2x2 && ((b == f2 && q == w2) || (b == w2 && q == f2)))
     { cs = 4; st = f2; wk = w2; }
   if(cs > 0)
      tenu = (w[st] >= 6 && w[wk] <= 1);
   return cs;
  }

// --- État du panneau ---
CTrade   g_trade;
string   g_prefix = "", g_suffix = "";
int      g_chartPair = -1;
int      g_sel     = -1;         // devise sélectionnée pour le détail
bool     g_trading = false;
bool     g_collapsed = false;
double   g_k  = 1.0;             // facteur pixels (échelle x DPI)
int      g_px = 0, g_py = 0;     // position du panneau (pixels écran)
bool     g_horiz = false;        // v1.27 : 3 colonnes côte à côte
int      g_cx = 0;               // décalage de la colonne en cours (px de la maquette)
int      g_TW = PW;              // largeur totale du panneau
int      g_H  = 541;             // hauteur courante (px maquette)
bool     g_drag = false, g_dragMoved = false, g_prevLeft = false;
int      g_dragDX = 0, g_dragDY = 0;
ulong    g_ignoreClickUntil = 0;
ulong    g_lastMouseMs = 0, g_lastMoveMs = 0;   // anti-blocage du glissement
long     g_lastTimerSec = 0;                     // dernier passage du minuteur (réveil)
string   g_msg = "";             // message temporaire (résultat d'un clic)
bool     g_msgBad = false;
ulong    g_msgUntil = 0;
string   g_gv = "";              // préfixe des variables globales
bool     g_prevShift = false, g_prevScroll = true, g_prevMouseEvt = false;
double   g_prevShiftSize = 20;
// registre des objets (pour déplacer tout le panneau d'un bloc)
string   g_objName[];
int      g_objRX[], g_objRY[];
bool     g_objUsed[];
bool     g_objHidden[];
int      g_objN = 0;
// symboles
string   G_OK, G_KO, G_UP, G_DN, G_RESET, G_GRIP, G_WARN, G_READ, G_SQ, G_ARROW, G_X, G_DOT;

//==================================================================
//  OUTILS
//==================================================================
ulong NowMs() { return GetMicrosecondCount() / 1000; }

string Num(double v, int digits)
  {
   string s = DoubleToString(v, digits);
   StringReplace(s, ".", ",");
   return s;
  }

string Pct(double v)
  {
   string sign = (v > 0.0000001) ? "+" : (v < -0.0000001 ? "-" : " ");
   return sign + Num(MathAbs(v), 2) + " %";
  }

color SignColor(double v) { return (v > 0.0000001) ? C_BULL : (v < -0.0000001 ? C_BEAR : C_T2); }

string AgeTxt(int s)
  {
   if(s < 120)   return IntegerToString(s) + " s";
   if(s < 7200)  return IntegerToString(s / 60) + " min";
   return IntegerToString(s / 3600) + " h";
  }

// N-ième dimanche d'un mois (minuit)
datetime NthSunday(const int year, const int month, const int nth)
  {
   MqlDateTime m;
   m.year = year; m.mon = month; m.day = 1; m.hour = 0; m.min = 0; m.sec = 0;
   datetime t = StructToTime(m);
   TimeToStruct(t, m);
   int day = (m.day_of_week == 0) ? 1 : 8 - m.day_of_week;
   m.day = day + 7 * (nth - 1);
   return StructToTime(m);
  }

// Décalage du serveur par rapport à UTC, en secondes.
// Il ne dépend PAS de l'horloge du PC (sauf choix « PC ») : l'heure du Bénin affichée
// doit donc être égale à l'heure réelle du Bénin si le décalage est le bon.
int ServerOffset()
  {
   if(InpSrvOffset == SRV_MANUAL)
      return InpSrvGmtHours * 3600;
   if(InpSrvOffset == SRV_EET_US)
     {
      datetime t = TimeTradeServer();
      MqlDateTime d;
      TimeToStruct(t, d);
      bool dst = (t >= NthSunday(d.year, 3, 2) && t < NthSunday(d.year, 11, 1));
      return (dst ? 3 : 2) * 3600;
     }
   double dd = (double)(TimeTradeServer() - TimeGMT());
   return (int)(MathRound(dd / 1800.0) * 1800.0);
  }

datetime BeninNow() { return TimeTradeServer() - ServerOffset() + 3600; }
datetime ServerToBenin(datetime t) { return t - ServerOffset() + 3600; }

// Variation de la devise a contre la devise b (positive = a gagne)
double SignedPct(int a, int b)
  {
   int i = g_pi[a][b];
   return (g_p[i].b == a) ? g_p[i].pct : -g_p[i].pct;
  }

string PairName(int a, int b) { return g_p[g_pi[a][b]].name; }

int PairIndexOfSymbol(string sym)
  {
   for(int i = 0; i < 28; i++)
      if(g_p[i].sym == sym)
         return i;
   return -1;
  }

//==================================================================
//  MOTEUR DE DUELS
//==================================================================
void BuildPairs()
  {
   // Détection automatique du préfixe / suffixe à partir du symbole du graphique
   g_prefix = InpSymbolPrefix;
   g_suffix = InpSymbolSuffix;
   if(InpSymbolPrefix == "" && InpSymbolSuffix == "")
     {
      string up = _Symbol;
      StringToUpper(up);
      for(int a = 0; a < 8 && g_prefix == "" && g_suffix == ""; a++)
         for(int c = 0; c < 8; c++)
           {
            if(a == c)
               continue;
            int pos = StringFind(up, CCY[a] + CCY[c]);
            if(pos >= 0)
              {
               g_prefix = StringSubstr(_Symbol, 0, pos);
               g_suffix = StringSubstr(_Symbol, pos + 6);
               break;
              }
           }
     }
   int n = 0;
   for(int i = 0; i < 8; i++)
      for(int j = i + 1; j < 8; j++)
        {
         g_p[n].name   = CCY[i] + CCY[j];
         g_p[n].sym    = g_prefix + g_p[n].name + g_suffix;
         g_p[n].b      = i;
         g_p[n].q      = j;
         g_p[n].exists = SymbolSelect(g_p[n].sym, true);   // ajoute au Market Watch
         g_p[n].refOk  = false;
         g_p[n].ref    = 0;
         g_p[n].hasTick = false;
         g_p[n].bid = 0;
         g_p[n].ask = 0;
         g_p[n].pct = 0;
         g_p[n].age = 0;
         g_p[n].fresh = false;
         g_p[n].sprPips = 0;
         g_pi[i][j] = n;
         g_pi[j][i] = n;
         n++;
        }
   for(int i = 0; i < 8; i++)
      g_pi[i][i] = 0;
   g_chartPair = PairIndexOfSymbol(_Symbol);
  }

// Dernière heure de référence passée, exprimée en heure du serveur
datetime RefTime()
  {
   if(InpRefMode == REF_COURTIER)
     {
      datetime t = iTime(_Symbol, PERIOD_D1, 0);      // ouverture du jour chez le courtier
      if(t > 0)
         return t;
     }
   datetime now = TimeTradeServer();
   int off = ServerOffset();
   MqlDateTime d;
   if(InpRefClock == REF_BENIN)
     {
      datetime nb = now - off + 3600;
      TimeToStruct(nb, d);
      d.hour = InpRefHour;
      d.min = 0;
      d.sec = 0;
      datetime rb = StructToTime(d);
      if(rb > nb)
         rb -= 86400;
      return rb - 3600 + off;
     }
   TimeToStruct(now, d);
   d.hour = InpRefHour;
   d.min = 0;
   d.sec = 0;
   datetime rs = StructToTime(d);
   if(rs > now)
      rs -= 86400;
   return rs;
  }

// Prix de référence = clôture de la dernière bougie M5 terminée avant l'heure de référence.
// Le même instant pour les 28 paires (jamais l'ouverture du jour propre à chaque symbole).
void LoadRef(int i)
  {
   if(InpRefMode == REF_COURTIER)
     {
      datetime dt = iTime(g_p[i].sym, PERIOD_D1, 0);
      double   op = iOpen(g_p[i].sym, PERIOD_D1, 0);
      if(dt <= 0 || op <= 0)
        {
         MqlRates tmp[];
         CopyRates(g_p[i].sym, PERIOD_D1, 0, 1, tmp);   // déclenche le chargement
         return;
        }
      if(dt != g_refTime)
         return;                                        // jour différent (week-end) : on attend
      g_p[i].ref = op;
      g_p[i].refOk = true;
      return;
     }
   if(!(bool)SeriesInfoInteger(g_p[i].sym, PERIOD_M5, SERIES_SYNCHRONIZED))
     {
      MqlRates tmp[];
      CopyRates(g_p[i].sym, PERIOD_M5, 0, 1, tmp);   // déclenche le chargement de l'historique
      return;
     }
   MqlRates r[];
   int n = CopyRates(g_p[i].sym, PERIOD_M5, g_refTime - 1, 1, r);
   if(n != 1)
      return;
   if(r[0].time >= g_refTime)
      return;
   if(r[0].time < g_refTime - 4 * 86400)
      return;                                         // historique incomplet : on attend
   if(r[0].close <= 0)
      return;
   g_p[i].ref = r[0].close;
   g_p[i].refOk = true;
  }

// v1.32 : le duel et le classement viennent de Devises quand il tourne (sinon le calcul du Gate reste)
bool GateFromDevises()
  {
   if(!InpDuelDevises || !GlobalVariableCheck("FAD_beat") || !GlobalVariableCheck("FAD_ver") || GlobalVariableGet("FAD_ver") < 107)
      return false;
   long age = (long)(TimeLocal() - (datetime)(long)GlobalVariableGet("FAD_beat"));
   if(age < 0 || age > 60)
      return false;
   string DC[8] = {"USD","EUR","GBP","JPY","AUD","NZD","CAD","CHF"};   // ordre de Devises
   int w[8], ord[8];
   double av[8];
   bool seen[8];
   ArrayInitialize(seen, false);
   for(int c = 0; c < 8; c++)
     {
      string k = "FAD_" + CCY[c] + "_";
      if(!GlobalVariableCheck(k + "wins"))
         return false;
      w[c] = (int)GlobalVariableGet(k + "wins");
      av[c] = GlobalVariableCheck(k + "avg") ? GlobalVariableGet(k + "avg") : 0;
      if(w[c] < 0 || w[c] > 7)
         return false;
     }
   for(int r = 0; r < 8; r++)
     {
      string kr = "FAD_rank" + IntegerToString(r);
      if(!GlobalVariableCheck(kr))
         return false;
      int dc = (int)GlobalVariableGet(kr);
      if(dc < 0 || dc > 7)
         return false;
      int gc = -1;
      for(int c = 0; c < 8; c++)
         if(CCY[c] == DC[dc])
            gc = c;
      if(gc < 0 || seen[gc])
         return false;
      seen[gc] = true;
      ord[r] = gc;
     }
   for(int c = 0; c < 8; c++)
     {
      g_wins[c] = w[c];
      g_avg[c] = av[c];
     }
   for(int r = 0; r < 8; r++)
      g_order[r] = ord[r];
   return true;
  }

void Compute()
  {
   ulong t0 = GetMicrosecondCount();
   datetime ref = RefTime();
   if(ref != g_refTime)
     {
      g_refTime = ref;
      for(int i = 0; i < 28; i++)
         g_p[i].refOk = false;
      g_havePrev = false;
     }
   datetime now = TimeTradeServer();
   int nReady = 0, nFresh = 0, worstAge = 0, minAge = INT_MAX;
   string missing = "", loading = "", worst = "";
   for(int i = 0; i < 28; i++)
     {
      g_p[i].hasTick = false;
      g_p[i].fresh = false;
      if(!g_p[i].exists)
        {
         if(missing == "")
            missing = g_p[i].sym;
         continue;
        }
      if(!g_p[i].refOk)
         LoadRef(i);
      MqlTick t;
      if(SymbolInfoTick(g_p[i].sym, t) && t.bid > 0)
        {
         g_p[i].hasTick = true;
         g_p[i].bid = t.bid;
         g_p[i].ask = t.ask;
         long age = (long)(now - t.time);
         g_p[i].age = (int)MathMax(0, age);
         int digits = (int)SymbolInfoInteger(g_p[i].sym, SYMBOL_DIGITS);
         double point = SymbolInfoDouble(g_p[i].sym, SYMBOL_POINT);
         double pip = (digits == 3 || digits == 5) ? point * 10.0 : point;
         g_p[i].sprPips = (pip > 0) ? (t.ask - t.bid) / pip : 0;
         if(g_p[i].refOk)
            g_p[i].pct = (t.bid / g_p[i].ref - 1.0) * 100.0;
        }
      if(!g_p[i].refOk || !g_p[i].hasTick)
        {
         if(loading == "")
            loading = g_p[i].name;
         continue;
        }
      nReady++;
      g_p[i].fresh = (g_p[i].age <= InpMaxStaleSec);
      if(g_p[i].fresh)
         nFresh++;
      if(g_p[i].age > worstAge)
        {
         worstAge = g_p[i].age;
         worst = g_p[i].name;
        }
      if(g_p[i].age < minAge)
         minAge = g_p[i].age;
     }
   g_ready = (nReady == 28);
   g_validPairs = nFresh;
   g_dataOk = (nFresh == 28);
   g_oldestAge = worstAge;
   g_marketClosed = (g_ready && minAge > 300);

   // Explication de l'état des données
   g_dataLong = "";
   g_dataShort = "";
   if(missing != "")
     {
      g_dataLong = missing + " : symbole introuvable (vérifier le suffixe)";
      g_dataShort = "données : " + missing + " absent";
     }
   else if(!g_ready)
     {
      g_dataLong = loading + " : historique en chargement (" + IntegerToString(nReady) + "/28)";
      g_dataShort = "données : chargement " + IntegerToString(nReady) + "/28";
     }
   else if(g_marketClosed)
     {
      g_dataLong = "Marché fermé : dernier tick il y a " + AgeTxt(minAge);
      g_dataShort = "données : marché fermé";
     }
   else if(!g_dataOk)
     {
      g_dataLong = worst + " sans tick depuis " + AgeTxt(worstAge) + " - paire manquante (" + IntegerToString(nFresh) + "/28)";
      g_dataShort = "données : " + worst + " muet " + AgeTxt(worstAge);
     }

   if(g_ready)
     {
      // Score x/7 et variation moyenne de chaque devise
      for(int a = 0; a < 8; a++)
        {
         int w = 0;
         double sum = 0;
         for(int b = 0; b < 8; b++)
           {
            if(a == b)
               continue;
            double v = SignedPct(a, b);
            if(v > 0)
               w++;
            sum += v;
           }
         g_wins[a] = w;
         g_avg[a] = sum / 7.0;
         g_order[a] = a;
        }
      // Classement : x/7 décroissant, puis moyenne décroissante
      for(int i = 0; i < 7; i++)
         for(int j = 0; j < 7 - i; j++)
           {
            int x = g_order[j], y = g_order[j + 1];
            if(g_wins[y] > g_wins[x] || (g_wins[y] == g_wins[x] && g_avg[y] > g_avg[x]))
              {
               g_order[j] = y;
               g_order[j + 1] = x;
              }
           }
      // Duels internes : le duel direct décide qui est n°1
      g_swapStrong = false;
      g_swapWeak = false;
      if(SignedPct(g_order[0], g_order[1]) < 0)          // la n°2 bat la n°1 -> elle devient n°1
        {
         int t1 = g_order[0];
         g_order[0] = g_order[1];
         g_order[1] = t1;
         g_swapStrong = true;
        }
      if(SignedPct(g_order[7], g_order[6]) > 0)          // la dernière bat l'avant-dernière -> elles s'inversent
        {
         int t2 = g_order[7];
         g_order[7] = g_order[6];
         g_order[6] = t2;
         g_swapWeak = true;
        }
      // v1.32 : Devises fait foi pour le duel et le classement (même moteur que tous les outils)
      if(GateFromDevises())
        {
         g_swapStrong = false;
         g_swapWeak = false;
        }
      // Changements de rang depuis le calcul précédent
      ulong ms = NowMs();
      for(int r = 0; r < 8; r++)
        {
         int c = g_order[r];
         if(g_havePrev && g_prevRank[c] != r)
           {
            g_arrow[c] = (g_prevRank[c] > r) ? 1 : -1;
            g_arrowUntil[c] = ms + 60000;
            g_flashUntil[c] = ms + 2500;
           }
         g_prevRank[c] = r;
        }
      g_havePrev = true;
      if(g_dataOk)
         g_lastFresh = now;
      if(g_sel < 0)
         g_sel = g_order[0];
     }
   g_calcMs = (double)(GetMicrosecondCount() - t0) / 1000.0;
  }

//==================================================================
//  VALIDATION
//==================================================================
// Point d'accroche : l'alignement 4 UT (M5, M15, H1, H4 : prix vs EMA50 + MACD)
// sera branché ici plus tard. Pour l'instant : « non vérifié ».
int AlignmentCheck(const string symbol, const int side)
  {
   return ALIGN_NOT_CHECKED;
  }

void EvalPair(const int pidx, GateEval &e)
  {
   e.inPairs = (pidx >= 0);
   e.pair = pidx;
   e.cas = 0;
   e.side = 0;
   e.strong = -1;
   e.weak = -1;
   e.tenu = false;
   e.dataOk = g_dataOk;
   e.align = ALIGN_NOT_CHECKED;
   e.valid = false;
   e.ses = false;
   if(!e.inPairs || !g_ready)
      return;
   int b = g_p[pidx].b, q = g_p[pidx].q;
   // Les 3 paires autorisées : 1x1 (forte n°1 x faible n°1), 1x2 (forte n°1 x faible n°2),
   // 2x1 (forte n°2 x faible n°1). La forte n°2 x faible n°2 est exclue.
   int f1 = g_order[0], f2 = g_order[1], w1 = g_order[7], w2 = g_order[6];
   if((b == f1 && q == w1) || (b == w1 && q == f1))
     {
      e.cas = 1;
      e.strong = f1;
      e.weak = w1;
     }
   else if((b == f1 && q == w2) || (b == w2 && q == f1))
     {
      e.cas = 2;
      e.strong = f1;
      e.weak = w2;
     }
   else if((b == f2 && q == w1) || (b == w1 && q == f2))
     {
      e.cas = 3;
      e.strong = f2;
      e.weak = w1;
     }
   else if(InpAllow2x2 && ((b == f2 && q == w2) || (b == w2 && q == f2)))
     {
      e.cas = 4;
      e.strong = f2;
      e.weak = w2;
     }
   if(e.cas > 0)
     {
      e.side = (b == e.strong) ? 1 : -1;   // achat si la forte est en base, vente sinon
      e.tenu = (g_wins[e.strong] >= 6 && g_wins[e.weak] <= 1);
      e.align = AlignmentCheck(g_p[pidx].sym, e.side);
     }
   bool alignOk = (!InpRequireAlignment || e.align != ALIGN_KO);
   e.valid = (e.dataOk && e.cas > 0 && (!InpRequireDuelTenu || e.tenu) && alignOk);
   // v1.37 : pas valide au duel du jour → on regarde la grille du duel de session
   if(!e.valid && InpAcceptSession)
     {
      int st, wk;
      bool tn;
      int cs = SesCase(CCY, b, q, st, wk, tn);
      if(cs > 0)
        {
         int sd = (b == st) ? 1 : -1;
         int al = AlignmentCheck(g_p[pidx].sym, sd);
         bool ok = (e.dataOk && (!InpRequireDuelTenu || tn) && (!InpRequireAlignment || al != ALIGN_KO));
         if(ok || e.cas == 0)
           {
            e.cas = cs;
            e.strong = st;
            e.weak = wk;
            e.side = sd;
            e.tenu = tn;
            e.align = al;
            e.valid = ok;
            e.ses = true;
           }
        }
     }
  }

string CasLabel(const int cas)
  {
   if(cas == 1)
      return "1" + G_X + "1";
   if(cas == 2)
      return "1" + G_X + "2";
   if(cas == 3)
      return "2" + G_X + "1";
   if(cas == 4)
      return "2" + G_X + "2";
   return "";
  }

string CasTxtDay(const GateEval &e)
  {
   if(e.cas == 1)
      return "1x1";
   if(e.cas == 2)
      return "1x2";
   if(e.cas == 3)
      return "2x1";
   if(e.cas == 4)
      return "2x2";
   return "HORS GRILLE";
  }

string CasTxt(const GateEval &e)
  {
   string s = CasTxtDay(e);
   return (e.ses && e.cas > 0) ? s + " session " + SesName() : s;
  }

// Les trois seules paires valides du moment (pour le message de refus)
string ValidPairsTxt()
  {
   if(!g_ready)
      return "";
   return PairName(g_order[0], g_order[7]) + " " + G_DOT + " " + PairName(g_order[0], g_order[6]) + " " + G_DOT + " " +
          PairName(g_order[1], g_order[7]) + (InpAllow2x2 ? " " + G_DOT + " " + PairName(g_order[1], g_order[6]) : "");
  }

// Valide une paire et un sens. Renvoie true si l'ordre est conforme à la règle.
bool Validate(const int pidx, const int side, string &cas, string &reasons)
  {
   GateEval e;
   EvalPair(pidx, e);
   cas = CasTxt(e);
   reasons = "";
   if(!e.inPairs)
      reasons += "paire hors des 28; ";
   if(!e.dataOk)
      reasons += (g_dataLong == "" ? "données indisponibles" : g_dataLong) + "; ";
   if(e.inPairs && g_ready && e.cas == 0)
      reasons += InpAllow2x2 ? "hors grille (ni 1x1, ni 1x2, ni 2x1, ni 2x2); " : "hors grille (ni 1x1, ni 1x2, ni 2x1); ";
   if(e.cas > 0 && InpRequireDuelTenu && !e.tenu)
      reasons += "duel non tenu; ";
   if(e.cas > 0 && side != e.side)
      reasons += "sens contraire au duel; ";
   if(e.cas > 0 && InpRequireAlignment && e.align == ALIGN_KO)
      reasons += "alignement 4 UT absent; ";
   return (e.valid && side == e.side);
  }

//==================================================================
//  JOURNAL CSV
//==================================================================
string Snapshot()
  {
   if(!g_ready)
      return "classement indisponible";
   string s = "";
   for(int r = 0; r < 8; r++)
     {
      int c = g_order[r];
      s += CCY[c] + " " + IntegerToString(g_wins[c]) + "/7 " + DoubleToString(g_avg[c], 2);
      if(r < 7)
         s += " | ";
     }
   return s;
  }

void LogCSV(string sym, string side, string verdict, string cas, string reasons,
            double lot, double price, double sl, double tp, string result)
  {
   if(!InpLogCSV)
      return;
   int h = FileOpen(InpLogFile, FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE)
     {
      Print("Journal : impossible d'ouvrir ", InpLogFile, " (erreur ", GetLastError(), ")");
      return;
     }
   if(FileSize(h) == 0)
      FileWriteString(h, "date_serveur;date_benin;symbole;sens;verdict;cas;raisons;classement;lot;prix;sl;tp;resultat\r\n");
   FileSeek(h, 0, SEEK_END);
   StringReplace(reasons, ";", ",");
   StringReplace(result, ";", ",");
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   string line = TimeToString(TimeTradeServer(), TIME_DATE | TIME_SECONDS) + ";" +
                 TimeToString(BeninNow(), TIME_DATE | TIME_SECONDS) + ";" +
                 sym + ";" + side + ";" + verdict + ";" + cas + ";" + reasons + ";" + Snapshot() + ";" +
                 DoubleToString(lot, 2) + ";" + DoubleToString(price, dg) + ";" +
                 DoubleToString(sl, dg) + ";" + DoubleToString(tp, dg) + ";" + result + "\r\n";
   FileWriteString(h, line);
   FileClose(h);
  }

//==================================================================
//  ORDRES
//==================================================================
double EditPrice(const string id)
  {
   string s = ObjectGetString(0, PFX + id, OBJPROP_TEXT);
   StringReplace(s, ",", ".");
   StringTrimLeft(s);
   StringTrimRight(s);
   return StringToDouble(s);
  }

int StepDigits(double step)
  {
   int d = 0;
   while(d < 8 && MathAbs(step * MathPow(10, d) - MathRound(step * MathPow(10, d))) > 1e-9)
      d++;
   return d;
  }

// Lot = risque / perte par lot entre le prix d'entrée et le stop.
// Achat : entrée à l'ask ; vente : entrée au bid -> le spread est compté dans la taille.
bool CalcLot(const int side, const double sl, double &lot, string &why)
  {
   lot = 0;
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0)
     {
      why = "pas de prix sur " + _Symbol;
      return false;
     }
   if(sl <= 0)
     {
      why = "stop loss manquant (saisir le SL en prix)";
      return false;
     }
   double entry = (side > 0) ? t.ask : t.bid;
   double dist = (side > 0) ? entry - sl : sl - entry;
   if(dist <= 0)
     {
      why = (side > 0) ? "stop du mauvais côté (achat : SL sous le prix)" : "stop du mauvais côté (vente : SL au-dessus du prix)";
      return false;
     }
   double lossPerLot = 0, profit = 0;
   if(OrderCalcProfit(side > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, profit) && profit < 0)
      lossPerLot = -profit;
   else
     {
      double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
      if(tv > 0 && ts > 0)
         lossPerLot = dist / ts * tv;
     }
   if(lossPerLot <= 0)
     {
      why = "valeur du tick indisponible";
      return false;
     }
   double risk = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double vmin = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double vmax = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0)
      step = 0.01;
   double raw = risk / lossPerLot;
   lot = MathFloor(raw / step + 1e-9) * step;
   if(lot < vmin)
     {
      why = "lot calculé sous le minimum (stop trop large pour ce risque)";
      lot = 0;
      return false;
     }
   if(lot > vmax)
      lot = vmax;
   lot = NormalizeDouble(lot, StepDigits(step));
   return true;
  }

//==================================================================
//  ORDRES LIMITE SUR LES NIVEAUX CLÉS (v1.20)
//  Achat : sur le niveau clé le plus proche SOUS le prix (P, Ouv, R1 si le prix va vers R2…).
//  Vente : sur le niveau clé le plus proche AU-DESSUS du prix (P, Ouv, S1 si le prix va vers S2…).
//  Pas d'annulation automatique. Lot = risque choisi / perte entre le niveau et le stop.
//==================================================================
struct LimitPlan
  {
   bool   ok;
   double lvl, sl, tp, lot;
   string lvlName, tpName, why;
   int    conf, chance;      // tenue du niveau (v1.24) : nb de confluences, chance estimée (%)
   bool   div;
   string confTxt;
  };

int KeyLevels(const string sym, double &L[], string &N[])
  {
   MqlRates d[];
   int nd = CopyRates(sym, PERIOD_D1, 0, 10, d);
   if(nd < 3)
      return 0;
   int y = -1;
   for(int i = nd - 2; i >= 0; i--)
     {
      MqlDateTime t;
      TimeToStruct(d[i].time, t);
      if(t.day_of_week != 0 && t.day_of_week != 6)
        {
         y = i;
         break;
        }
     }
   if(y < 0)
      return 0;
   double H = d[y].high, B = d[y].low, C = d[y].close, P = (H + B + C) / 3.0;
   ArrayResize(L, 11);
   ArrayResize(N, 11);
   L[0] = P;               N[0] = "P";
   L[1] = 2 * P - B;       N[1] = "R1";
   L[2] = 2 * P - H;       N[2] = "S1";
   L[3] = P + (H - B);     N[3] = "R2";
   L[4] = P - (H - B);     N[4] = "S2";
   L[5] = H + 2 * (P - B); N[5] = "R3";
   L[6] = B - 2 * (H - P); N[6] = "S3";
   L[7] = d[nd - 1].open;  N[7] = "Ouv";
   L[8] = H;               N[8] = "H veille";
   L[9] = B;               N[9] = "B veille";
   MqlRates w[];
   if(CopyRates(sym, PERIOD_W1, 0, 1, w) == 1)
     {
      L[10] = w[0].open;
      N[10] = "Ouv sem";
      return 11;
     }
   return 10;
  }

double AtrM15(const string sym)
  {
   MqlRates m[];
   int n = CopyRates(sym, PERIOD_M15, 1, 30, m);
   if(n < 16)
      return 0;
   double a = 0;
   for(int i = 1; i < n; i++)
     {
      double tr = MathMax(m[i].high - m[i].low, MathMax(MathAbs(m[i].high - m[i - 1].close), MathAbs(m[i].low - m[i - 1].close)));
      a = (i == 1) ? tr : (a * 13.0 + tr) / 14.0;
     }
   return a;
  }

double PipSz(const string sym)
  {
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   return (dg == 3 || dg == 5) ? pt * 10.0 : pt;
  }

bool CalcLotAt(const string sym, const int side, const double entry, const double sl, double &lot, string &why)
  {
   lot = 0;
   double dist = side * (entry - sl);
   if(sl <= 0 || dist <= 0)
     {
      why = "stop du mauvais côté du niveau";
      return false;
     }
   double lossPerLot = 0, profit = 0;
   if(OrderCalcProfit(side > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, 1.0, entry, sl, profit) && profit < 0)
      lossPerLot = -profit;
   else
     {
      double tv = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE_LOSS), ts = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      if(tv > 0 && ts > 0)
         lossPerLot = dist / ts * tv;
     }
   if(lossPerLot <= 0)
     {
      why = "valeur du tick indisponible";
      return false;
     }
   double risk = AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double step = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP), vmin = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN), vmax = SymbolInfoDouble(sym, SYMBOL_VOLUME_MAX);
   if(step <= 0)
      step = 0.01;
   lot = MathFloor(risk / lossPerLot / step + 1e-9) * step;
   if(lot < vmin)
     {
      why = "lot sous le minimum (stop trop large pour ce risque)";
      lot = 0;
      return false;
     }
   if(lot > vmax)
      lot = vmax;
   lot = NormalizeDouble(lot, StepDigits(step));
   return true;
  }

//==================================================================
//  TENUE DU NIVEAU (v1.24) — test sur 12 mois, 28 paires, ~3 100 retours sur niveau
//  dans le sens du duel : tient 48 % sans rien ; 55 % avec 1 confluence ; 57 % avec
//  divergence du repli ; 60 % les deux ; 65 % avec 2 confluences ou plus.
//  La vitesse du repli et l'histogramme qui faiblit ne prédisent rien (non utilisés).
//==================================================================
double EmaLast(const string sym, const ENUM_TIMEFRAMES tf, const int per)
  {
   double c[];
   int n = CopyClose(sym, tf, 0, per * 6, c);
   if(n < per * 2)
      return 0;
   double k = 2.0 / (per + 1.0), e = c[0];
   for(int i = 1; i < n; i++)
      e = c[i] * k + e * (1.0 - k);
   return e;
  }

// Divergence du repli en M5 depuis l'ouverture du jour : le repli fait un nouvel extrême
// mais la ligne MACD (12,26) reste au-dessus (achat) / au-dessous (vente) de son extrême du repli.
bool PullbackDiv(const string sym, const int side)
  {
   MqlRates d[];
   if(CopyRates(sym, PERIOD_D1, 0, 1, d) != 1)
      return false;
   double c[];
   datetime tm[];
   int n = CopyClose(sym, PERIOD_M5, 0, 400, c);
   if(n < 120 || CopyTime(sym, PERIOD_M5, 0, 400, tm) != n)
      return false;
   double m[];
   ArrayResize(m, n);
   double k1 = 2.0 / 13.0, k2 = 2.0 / 27.0, e1 = c[0], e2 = c[0];
   for(int i = 0; i < n; i++)
     {
      e1 = c[i] * k1 + e1 * (1 - k1);
      e2 = c[i] * k2 + e2 * (1 - k2);
      m[i] = e2 == 0 ? 0 : e1 - e2;
     }
   int s0 = n - 1;
   while(s0 > 0 && tm[s0 - 1] >= d[0].time)
      s0--;
   if(n - s0 < 10)
      return false;
   int pk = s0;
   for(int i = s0; i < n; i++)
      if(side * c[i] > side * c[pk])
         pk = i;
   if(n - 1 - pk < 8)
      return false;
   double pMin = side * c[pk], mMin = side * m[pk];
   for(int i = pk; i < n - 1; i++)
     {
      pMin = MathMin(pMin, side * c[i]);
      mMin = MathMin(mMin, side * m[i]);
     }
   return (side * c[n - 1] <= pMin && side * m[n - 1] > mMin);
  }

int LevelConf(const double lv, const int self, const double &L[], const string &N[], const int n,
              const double e15, const double eh1, const double tol, string &txt)
  {
   int k = 0;
   txt = "";
   for(int i = 0; i < n; i++)
      if(i != self && MathAbs(L[i] - lv) <= tol)
        {
         k++;
         txt += (txt == "" ? "" : " + ") + N[i];
        }
   if(e15 > 0 && MathAbs(e15 - lv) <= tol)
     {
      k++;
      txt += (txt == "" ? "" : " + ") + "MM50 M15";
     }
   if(eh1 > 0 && MathAbs(eh1 - lv) <= tol)
     {
      k++;
      txt += (txt == "" ? "" : " + ") + "MM50 H1";
     }
   return k;
  }

int TenueChance(const int conf, const bool div)
  {
   if(conf >= 2)
      return 65;
   if(conf == 1 && div)
      return 60;
   if(div)
      return 57;
   if(conf == 1)
      return 55;
   return 48;
  }

//==================================================================
//  LECTURE DU NIVEAU (v1.25) — à lire quand le prix revient sur le niveau, au lieu d'y poser un ordre.
//  ① Niveau : confluences   ② Repli : divergence   ③ Famille : les 12 paires sœurs (forte contre les
//  autres, autres contre la faible) reculent-elles aussi ?
//  Test 12 mois : rien = 48 % · confluence/divergence + toute la famille recule = 54 % ·
//  confluence/divergence + repli isolé = 60 % (65 % avec 2 confluences). La famille seule ne dit rien.
//==================================================================
struct LevelRead
  {
   bool   ok;
   string name, confTxt, verdict, act;
   double lvl, dist, broken;   // dist en ATR M15 (positif = le prix est encore devant le niveau)
   int    conf, famBack, famN, chance;
   bool   div, iso;
   color  col;
  };

int FamilyBack(const int st, const int wk, int &nTot)
  {
   int back = 0;
   nTot = 0;
   for(int o = 0; o < 8; o++)
     {
      if(o == st || o == wk)
         continue;
      for(int k = 0; k < 2; k++)
        {
         int a = (k == 0) ? st : o, b = (k == 0) ? o : wk;   // a doit battre b
         int i = g_pi[a][b];
         if(i < 0 || !g_p[i].exists)
            continue;
         double c[];
         if(CopyClose(g_p[i].sym, PERIOD_M5, 1, InpFamilyBars + 1, c) != InpFamilyBars + 1)
            continue;
         double at = AtrM15(g_p[i].sym);
         if(at <= 0)
            continue;
         double mv = (c[InpFamilyBars] - c[0]) / at * ((g_p[i].b == a) ? 1 : -1);
         nTot++;
         if(mv < -0.5)
            back++;
        }
     }
   return back;
  }

void ReadLevel(const int pidx, const int st, const int wk, const int side, LevelRead &R)
  {
   R.ok = false;
   R.name = "";
   R.confTxt = "";
   R.verdict = "";
   R.act = "";
   R.conf = 0;
   R.div = false;
   R.iso = true;
   R.chance = 0;
   R.famBack = 0;
   R.famN = 0;
   R.col = C_T2;
   if(pidx < 0 || side == 0)
      return;
   string sym = g_p[pidx].sym;
   double L[];
   string N[];
   int n = KeyLevels(sym, L, N);
   MqlTick t;
   double a = AtrM15(sym);
   if(n == 0 || a <= 0 || !SymbolInfoTick(sym, t) || t.bid <= 0)
      return;
   double price = (side > 0) ? t.bid : t.ask;
   int best = -1;
   for(int i = 0; i < n; i++)
     {
      double dd = side * (price - L[i]);
      if(dd < -0.1 * a)                                   // niveau déjà dépassé
         continue;
      if(best < 0 || dd < side * (price - L[best]))
         best = i;
     }
   if(best < 0)
      return;
   double e15 = EmaLast(sym, PERIOD_M15, 50), eh1 = EmaLast(sym, PERIOD_H1, 50);
   R.lvl = L[best];
   R.name = N[best];
   R.dist = side * (price - L[best]) / a;
   R.conf = LevelConf(L[best], best, L, N, n, e15, eh1, InpTenueConfAtr * a, R.confTxt);
   R.div = PullbackDiv(sym, side);
   R.famBack = FamilyBack(st, wk, R.famN);
   R.iso = (R.famN == 0 || R.famBack * 12 <= 5 * R.famN);
   R.broken = L[best] - side * 0.6 * a;
   bool has = (R.conf > 0 || R.div);
   if(has && R.iso)
     {
      R.chance = (R.conf >= 2) ? 65 : 60;
      R.verdict = "Lecture : niveau soutenu, paire seule à reculer";
      R.act = "Attendre la reprise : cassure M3 dans le sens du duel, puis entrer.";
      R.col = C_BULL;
     }
   else if(has)
     {
      R.chance = 54;
      R.verdict = "Lecture : niveau soutenu, mais toute la famille recule";
      R.act = "Prudence : entrer seulement si la reprise M3 est nette, lot réduit.";
      R.col = C_WARN;
     }
   else
     {
      R.chance = 48;
      R.verdict = "Lecture : rien ne soutient ce niveau";
      R.act = "Regarder seulement. Le niveau suivant sera peut-être meilleur.";
      R.col = C_BEAR_TXT;
     }
   R.ok = true;
  }

string ReadShort(const LevelRead &R)
  {
   return R.name + " · niveau " + (R.conf > 0 ? G_OK + " " + IntegerToString(R.conf) + " confl." : G_KO)
          + " · repli " + (R.div ? G_OK + " div." : G_KO) + " · famille " + (R.iso ? G_OK + " isolé" : G_KO + " recule") + " (" + IntegerToString(R.famBack) + "/" + IntegerToString(R.famN) + ")";
  }

// surveillance des paires de la grille : alerte à l'arrivée sur le niveau, réarmée quand le prix s'éloigne
void SetMsg(const string txt, const bool bad);
bool   g_lvArmed[28];
string g_lvKey[28];
ulong  g_lvLastScan = 0;

void ScanLevelAlerts()
  {
   if(!InpLevelAlerts || !g_ready || NowMs() - g_lvLastScan < 10000)
      return;
   g_lvLastScan = NowMs();
   for(int i = 0; i < 28; i++)
     {
      if(!g_p[i].exists)
         continue;
      GateEval e;
      EvalPair(i, e);
      if(e.cas == 0)
        {
         g_lvArmed[i] = false;
         continue;
        }
      LevelRead R;
      ReadLevel(i, e.strong, e.weak, e.side, R);
      if(!R.ok)
         continue;
      string key = R.name + DoubleToString(R.lvl, 6);
      if(key != g_lvKey[i])
        {
         g_lvKey[i] = key;
         g_lvArmed[i] = (R.dist >= InpLevelAwayAtr);
        }
      if(R.dist >= InpLevelAwayAtr)
         g_lvArmed[i] = true;
      if(g_lvArmed[i] && R.dist <= InpLevelArriveAtr)
        {
         g_lvArmed[i] = false;
         int dg = (int)SymbolInfoInteger(g_p[i].sym, SYMBOL_DIGITS);
         string txt = g_p[i].name + " " + (e.side > 0 ? "ACHAT" : "VENTE") + " arrive sur " + R.name + " " + DoubleToString(R.lvl, dg)
                      + " : " + R.verdict + ". " + ReadShort(R) + ". " + R.act + " Cédé si clôture M15 au-delà de " + DoubleToString(R.broken, dg) + ".";
         if(FadFresh())
            txt += " Devises : " + CCY[e.strong] + " retournement " + IntegerToString((int)FadGet(CCY[e.strong], "risk")) + " %"
                   + (FadGet(CCY[e.strong], "fin") > 0 ? " (fin corr. H1)" : "") + " · " + CCY[e.weak] + " retournement "
                   + IntegerToString((int)FadGet(CCY[e.weak], "risk")) + " %" + (FadGet(CCY[e.weak], "fin") > 0 ? " (fin corr. H1)" : "") + ".";
         Alert("ForexAverage Niveau : ", txt);
         Print("ForexAverage Niveau : ", txt);
         SetMsg(txt, false);
        }
     }
  }

string TenueTxt(const LimitPlan &R)
  {
   string s = "Zone " + R.lvlName + " · ";   // v1.31 : plus de % (non confirmé face à des niveaux factices)
   s += (R.conf > 0 ? "confluence " + R.confTxt : "aucune confluence");
   s += (R.div ? " · divergence du repli" : "");
   return s;
  }

void MakeLimit(const string sym, const int side, const double slIn, const double tpIn, LimitPlan &R)
  {
   R.ok = false;
   R.lvl = 0;
   R.sl = 0;
   R.tp = 0;
   R.lot = 0;
   R.lvlName = "";
   R.tpName = "";
   R.why = "";
   R.conf = 0;
   R.chance = 0;
   R.div = false;
   R.confTxt = "";
   double L[];
   string N[];
   int n = KeyLevels(sym, L, N);
   MqlTick t;
   if(n == 0 || !SymbolInfoTick(sym, t) || t.bid <= 0)
     {
      R.why = "niveaux du jour indisponibles";
      return;
     }
   double a = AtrM15(sym);
   if(a <= 0)
     {
      R.why = "ATR M15 indisponible";
      return;
     }
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   double price = (side > 0) ? t.ask : t.bid;
   double minD = MathMax(InpLimitMinAtr * a, (SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) + 2) * pt);
   double e15 = EmaLast(sym, PERIOD_M15, 50), eh1 = EmaLast(sym, PERIOD_H1, 50), tol = InpTenueConfAtr * a;
   bool dv = PullbackDiv(sym, side);
   int best = -1, bestConf = 0;
   string bestTxt = "";
   for(int i = 0; i < n; i++)
     {
      double dd = side * (price - L[i]);
      if(dd < minD || (best >= 0 && dd >= side * (price - L[best])))
         continue;
      string tx = "";
      int cf = LevelConf(L[i], i, L, N, n, e15, eh1, tol, tx);
      if(InpLimitConfOnly && cf == 0 && !dv)
         continue;
      best = i;
      bestConf = cf;
      bestTxt = tx;
     }
   if(best < 0)
     {
      R.why = InpLimitConfOnly ? "aucun niveau en confluence derrière le prix" : "aucun niveau clé derrière le prix";
      return;
     }
   R.lvl = NormalizeDouble(L[best], dg);
   R.lvlName = N[best];
   R.conf = bestConf;
   R.confTxt = bestTxt;
   R.div = dv;
   R.chance = TenueChance(bestConf, dv);
   if(slIn > 0 && side * (R.lvl - slIn) > 0)
      R.sl = NormalizeDouble(slIn, dg);
   else
      R.sl = NormalizeDouble(R.lvl - side * InpLimitStopAtr * a, dg);
   if(tpIn > 0 && side * (tpIn - R.lvl) > 0)
     {
      R.tp = NormalizeDouble(tpIn, dg);
      R.tpName = "ton TP";
     }
   else
     {
      int bt = -1;
      for(int i = 0; i < n; i++)
        {
         double dd = side * (L[i] - price);
         if(dd >= 0.5 * a && (bt < 0 || dd < side * (L[bt] - price)))
            bt = i;
        }
      if(bt >= 0)
        {
         R.tp = NormalizeDouble(L[bt], dg);
         R.tpName = N[bt];
        }
     }
   string w = "";
   if(!CalcLotAt(sym, side, R.lvl, R.sl, R.lot, w))
     {
      R.why = w;
      return;
     }
   R.ok = true;
  }

string LimitTxt(const LimitPlan &R, const string sym)
  {
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pp = PipSz(sym);
   return R.lvlName + " " + DoubleToString(R.lvl, dg) + " · SL " + DoubleToString(R.sl, dg) + " (" + Num(MathAbs(R.lvl - R.sl) / pp, 1) + " p) · TP "
          + (R.tp > 0 ? R.tpName + " " + DoubleToString(R.tp, dg) : "aucun") + " · " + Num(R.lot, 2) + " lot";
  }

bool SendLimit(const string sym, const int side, const LimitPlan &R, const string cmt)
  {
   if(side > 0)
      return g_trade.BuyLimit(R.lot, R.lvl, sym, R.sl, R.tp, ORDER_TIME_GTC, 0, cmt);
   return g_trade.SellLimit(R.lot, R.lvl, sym, R.sl, R.tp, ORDER_TIME_GTC, 0, cmt);
  }

void SetMsg(const string txt, const bool bad)
  {
   g_msg = txt;
   g_msgBad = bad;
   g_msgUntil = NowMs() + 10000;
  }

// Fenêtre horaire : pas de trade entre 23h et l'heure choisie (Bénin)
bool TradeHourOK()
  {
   if(InpTradeFromH <= 0)
      return true;
   MqlDateTime d;
   TimeToStruct(BeninNow(), d);
   return (d.hour >= InpTradeFromH && d.hour < 23);
  }

void OnTradeClick(const int side)
  {
   Compute();
   string cas = "", reasons = "";
   string sideTxt = (side > 0) ? "ACHAT" : "VENTE";
   bool ok = Validate(g_chartPair, side, cas, reasons);
   if(ok && !TradeHourOK())
     {
      ok = false;
      reasons = "pas de trade avant " + IntegerToString(InpTradeFromH) + "h00 (Bénin, ouverture Tokyo)";
     }
   if(ok && !g_trading)
     {
      ok = false;
      reasons = "mode lecture (TRADING OFF)";
     }
   if(ok && (!(bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !(bool)MQLInfoInteger(MQL_TRADE_ALLOWED)))
     {
      ok = false;
      reasons = "Algo Trading désactivé dans MetaTrader";
     }
   double sl = EditPrice("esl"), tp = EditPrice("etp");
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   sl = NormalizeDouble(sl, dg);
   tp = NormalizeDouble(tp, dg);
   MqlTick t;
   double price = 0;
   if(SymbolInfoTick(_Symbol, t))
      price = (side > 0) ? t.ask : t.bid;
   if(InpLimitOrders)
     {
      if(!ok)
        {
         SetMsg("Refus : " + reasons, true);
         LogCSV(_Symbol, sideTxt, "REFUSE", cas, reasons, 0, price, sl, tp, "aucun ordre");
         Draw();
         return;
        }
      LimitPlan R;
      MakeLimit(_Symbol, side, sl, tp, R);
      if(!R.ok)
        {
         SetMsg("Refus : " + R.why, true);
         LogCSV(_Symbol, sideTxt, "REFUSE", cas, R.why, 0, price, sl, tp, "aucun ordre");
         Draw();
         return;
        }
      bool sentL = SendLimit(_Symbol, side, R, cas);
      uint rcL = g_trade.ResultRetcode();
      string resL = LimitTxt(R, _Symbol);
      if(sentL && (rcL == TRADE_RETCODE_DONE || rcL == TRADE_RETCODE_PLACED))
        {
         SetMsg(sideTxt + " LIMITE placé : " + resL + " · " + TenueTxt(R), false);
         LogCSV(_Symbol, sideTxt, "LIMITE PLACE", cas, "", R.lot, R.lvl, R.sl, R.tp, resL);
        }
      else
        {
         string errL = "ordre limite rejeté (" + IntegerToString((int)rcL) + ") " + g_trade.ResultRetcodeDescription();
         SetMsg(errL, true);
         LogCSV(_Symbol, sideTxt, "LIMITE REJETE", cas, "", R.lot, R.lvl, R.sl, R.tp, errL);
        }
      Draw();
      return;
     }
   double lot = 0;
   if(ok)
     {
      string why = "";
      if(!CalcLot(side, sl, lot, why))
        {
         ok = false;
         reasons = why;
        }
     }
   if(ok && tp > 0 && ((side > 0 && tp <= price) || (side < 0 && tp >= price)))
     {
      ok = false;
      reasons = "take profit du mauvais côté";
     }
   if(!ok)
     {
      SetMsg("Refus : " + reasons, true);
      LogCSV(_Symbol, sideTxt, "REFUSE", cas, reasons, lot, price, sl, tp, "aucun ordre");
      Draw();
      return;
     }
   bool sent = (side > 0) ? g_trade.Buy(lot, _Symbol, 0.0, sl, tp, cas)
                          : g_trade.Sell(lot, _Symbol, 0.0, sl, tp, cas);
   uint rc = g_trade.ResultRetcode();
   if(sent && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL))
     {
      string res = "envoyé : " + Num(lot, 2) + " lot à " + DoubleToString(g_trade.ResultPrice(), dg);
      SetMsg(sideTxt + " " + res, false);
      LogCSV(_Symbol, sideTxt, "AUTORISE", cas, "", lot, g_trade.ResultPrice(), sl, tp, res);
     }
   else
     {
      string err = "ordre rejeté (" + IntegerToString((int)rc) + ") " + g_trade.ResultRetcodeDescription();
      SetMsg(err, true);
      LogCSV(_Symbol, sideTxt, "AUTORISE", cas, "", lot, price, sl, tp, err);
     }
   Draw();
  }

//==================================================================
//  PANNEAU : primitives de dessin (objets natifs uniquement)
//==================================================================
int S(const double px) { return (int)MathRound(px * g_k); }
int F(const double pt) { return (int)MathMax(6, MathRound(pt * InpPanelScale / 100.0)); }

// Largeur d'un texte, en px de la maquette
int TW(const string txt, const string font, const int pt)
  {
   uint w = 0, h = 0;
   TextSetFont(font, -F(pt) * 10);
   TextGetSize(txt, w, h);
   return (int)MathCeil((double)w / g_k);
  }

// Raccourcit un texte pour qu'il tienne dans maxW px (maquette)
string Fit(string txt, const string font, const int pt, const int maxW)
  {
   if(TW(txt, font, pt) <= maxW)
      return txt;
   while(StringLen(txt) > 4 && TW(txt + "...", font, pt) > maxW)
      txt = StringSubstr(txt, 0, StringLen(txt) - 2);
   return txt + "...";
  }

int Reg(const string n)
  {
   for(int i = 0; i < g_objN; i++)
      if(g_objName[i] == n)
         return i;
   g_objN++;
   ArrayResize(g_objName, g_objN, 64);
   ArrayResize(g_objRX, g_objN, 64);
   ArrayResize(g_objRY, g_objN, 64);
   ArrayResize(g_objUsed, g_objN, 64);
   ArrayResize(g_objHidden, g_objN, 64);
   g_objName[g_objN - 1] = n;
   g_objUsed[g_objN - 1] = false;
   g_objHidden[g_objN - 1] = false;
   return g_objN - 1;
  }

void Place(const string n, const int x, const int y)
  {
   int i = Reg(n);
   g_objRX[i] = S(x + g_cx);
   g_objRY[i] = S(y);
   g_objUsed[i] = true;
   // on ne touche à l'objet que si quelque chose change (une saisie SL / TP en cours n'est pas dérangée)
   if(ObjectGetInteger(0, n, OBJPROP_XDISTANCE) != g_px + g_objRX[i])
      ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px + g_objRX[i]);
   if(ObjectGetInteger(0, n, OBJPROP_YDISTANCE) != g_py + g_objRY[i])
      ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py + g_objRY[i]);
   if(g_objHidden[i])
     {
      ObjectSetInteger(0, n, OBJPROP_TIMEFRAMES, OBJ_ALL_PERIODS);
      g_objHidden[i] = false;
     }
  }

void Common(const string n)
  {
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTED, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
  }

void Rect(const string id, const int x, const int y, const int w, const int h, const color bg, const color border)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      Common(n);
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
     }
   Place(n, x, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, MathMax(1, S(w)));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, MathMax(1, S(h)));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, border);
  }

void TextOne(const string id, const int x, const int y, string txt, const color c, const string font,
          const int pt, const ENUM_ANCHOR_POINT anchor = ANCHOR_LEFT_UPPER)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      Common(n);
     }
   if(txt == "")
      txt = " ";
   Place(n, x, y);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, anchor);
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, F(pt));
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

string g_longIds = "|";   // v1.30 : étiquettes déjà découpées en morceaux (pour effacer les morceaux en trop)

// v1.30 : MT5 coupe le texte d'une étiquette au-delà de 63 caractères.
// Un texte plus long est découpé (aux espaces) en morceaux posés bout à bout : il s'affiche en entier.
int SplitLong(const string txt, string &part[])
  {
   ArrayResize(part, 0);
   string rest = txt;
   int n = 0;
   while(StringLen(rest) > 60)
     {
      int cut = 60;
      for(int j = 60; j > 30; j--)
         if(StringGetCharacter(rest, j - 1) == ' ')
           {
            cut = j;
            break;
           }
      ArrayResize(part, n + 1);
      part[n] = StringSubstr(rest, 0, cut);
      n++;
      rest = StringSubstr(rest, cut);
     }
   ArrayResize(part, n + 1);
   part[n] = rest;
   return n + 1;
  }

void Text(const string id, const int x, const int y, string txt, const color c, const string font, const int pt,
          const ENUM_ANCHOR_POINT anchor = ANCHOR_LEFT_UPPER)
  {
   if(StringLen(txt) > 60 && (anchor == ANCHOR_LEFT_UPPER || anchor == ANCHOR_RIGHT_UPPER || anchor == ANCHOR_UPPER))
     {
      string part[];
      int np = SplitLong(txt, part);
      int xx = x;
      if(anchor == ANCHOR_RIGHT_UPPER)
         xx = x - TW(txt, font, pt);
      else if(anchor == ANCHOR_UPPER)
         xx = x - TW(txt, font, pt) / 2;
      for(int k = 0; k < np; k++)
        {
         TextOne((k == 0) ? id : id + "~" + IntegerToString(k), xx, y, part[k], c, font, pt, ANCHOR_LEFT_UPPER);
         xx += TW(part[k], font, pt);
        }
      for(int k = np; k < 6; k++)
         ObjectDelete(0, PFX + id + "~" + IntegerToString(k));
      if(StringFind(g_longIds, "|" + id + "|") < 0)
         g_longIds += id + "|";
      return;
     }
   TextOne(id, x, y, txt, c, font, pt, anchor);
   if(StringFind(g_longIds, "|" + id + "|") >= 0)     // ce texte était long : on retire ses anciens morceaux
     {
      for(int k = 1; k < 6; k++)
         ObjectDelete(0, PFX + id + "~" + IntegerToString(k));
      StringReplace(g_longIds, "|" + id + "|", "|");
     }
  }

void Btn(const string id, const int x, const int y, const int w, const int h, const string txt,
         const color bg, const color fg, const color border, const string font, const int pt)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      Common(n);
     }
   Place(n, x, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, S(w));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, S(h));
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, F(pt));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, fg);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, border);
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

// Champ de saisie : créé une fois, son texte n'est jamais écrasé par le dessin
void EditBox(const string id, const int x, const int y, const int w, const int h)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_EDIT, 0, 0, 0);
      Common(n);
      ObjectSetString(0, n, OBJPROP_TEXT, "");
      ObjectSetInteger(0, n, OBJPROP_ALIGN, ALIGN_RIGHT);
      ObjectSetInteger(0, n, OBJPROP_READONLY, false);
      ObjectSetInteger(0, n, OBJPROP_XSIZE, S(w));
      ObjectSetInteger(0, n, OBJPROP_YSIZE, S(h));
      ObjectSetString(0, n, OBJPROP_FONT, FONT_NUM);
      ObjectSetInteger(0, n, OBJPROP_FONTSIZE, F(8));
      ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C_EDIT_BG);
      ObjectSetInteger(0, n, OBJPROP_COLOR, C_T1);
      ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, C_CTL);
     }
   ObjectSetInteger(0, n, OBJPROP_XSIZE, S(w));           // v1.33 : la taille suit la mise en page (cases Entrée / SL / TP)
   ObjectSetInteger(0, n, OBJPROP_YSIZE, S(h));
   Place(n, x, y);
  }

// Pastille (fond + texte centré) alignée à droite sur xRight. Renvoie sa largeur.
int PillR(const string id, const int xRight, const int y, const int h, const string txt,
          const color bg, const color border, const color fg, const string font, const int pt)
  {
   int w = TW(txt, font, pt) + 10;
   Rect(id + "_b", xRight - w, y, w, h, bg, border);
   Text(id + "_t", xRight - w / 2, y, txt, fg, font, pt, ANCHOR_UPPER);
   return w;
  }

// Pastille alignée à gauche sur xLeft. Renvoie sa largeur.
int PillL(const string id, const int xLeft, const int y, const int h, const string txt,
          const color bg, const color border, const color fg, const string font, const int pt)
  {
   int w = TW(txt, font, pt) + 10;
   Rect(id + "_b", xLeft, y, w, h, bg, border);
   Text(id + "_t", xLeft + w / 2, y, txt, fg, font, pt, ANCHOR_UPPER);
   return w;
  }

void BeginPass()
  {
   for(int i = 0; i < g_objN; i++)
      g_objUsed[i] = false;
  }

// Les objets non dessinés pendant cette passe sont masqués (pas supprimés)
void EndPass()
  {
   for(int i = 0; i < g_objN; i++)
      if(!g_objUsed[i] && !g_objHidden[i])
        {
         ObjectSetInteger(0, g_objName[i], OBJPROP_TIMEFRAMES, OBJ_NO_PERIODS);
         g_objHidden[i] = true;
        }
  }

void MoveAll()
  {
   for(int i = 0; i < g_objN; i++)
     {
      if(g_objHidden[i])
         continue;
      ObjectSetInteger(0, g_objName[i], OBJPROP_XDISTANCE, g_px + g_objRX[i]);
      ObjectSetInteger(0, g_objName[i], OBJPROP_YDISTANCE, g_py + g_objRY[i]);
     }
  }

//==================================================================
//  PANNEAU : position (déplacement, limites, mémoire)
//==================================================================
void ClampPos()
  {
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   int maxX = cw - S(g_TW), maxY = ch - S(g_H);
   if(g_px > maxX)
      g_px = maxX;
   if(g_py > maxY)
      g_py = maxY;
   if(g_px < 0)
      g_px = 0;
   if(g_py < 0)
      g_py = 0;
  }

void DefaultPos()
  {
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   int m = S(8);
   bool right  = (InpPanelCorner == CORNER_RIGHT_UPPER || InpPanelCorner == CORNER_RIGHT_LOWER);
   bool bottom = (InpPanelCorner == CORNER_LEFT_LOWER  || InpPanelCorner == CORNER_RIGHT_LOWER);
   g_px = right  ? cw - S(g_TW) - m : m;
   g_py = bottom ? ch - S(g_H) - m : m;
   if(InpPanelStartX >= 0)
      g_px = InpPanelStartX;
   if(InpPanelStartY >= 0)
      g_py = InpPanelStartY;
   ClampPos();
  }

void SavePos()
  {
   GlobalVariableSet(g_gv + "_x", g_px);
   GlobalVariableSet(g_gv + "_y", g_py);
   GlobalVariableSet(g_gv + "_c", g_collapsed ? 1 : 0);
   GlobalVariableSet(g_gv + "_h", g_horiz ? 1 : 0);
   // v1.27 : la dernière mise en page devient celle de tout nouveau graphique
   GlobalVariableSet("FAG_last_x", g_px);
   GlobalVariableSet("FAG_last_y", g_py);
   GlobalVariableSet("FAG_last_h", g_horiz ? 1 : 0);
  }

void LoadPos()
  {
   g_collapsed = !InpShowLiveCalc;
   if(GlobalVariableCheck(g_gv + "_c"))
      g_collapsed = (GlobalVariableGet(g_gv + "_c") > 0.5);
   g_horiz = InpHorizontal;
   if(GlobalVariableCheck(g_gv + "_h"))
      g_horiz = (GlobalVariableGet(g_gv + "_h") > 0.5);
   else if(GlobalVariableCheck("FAG_last_h"))
      g_horiz = (GlobalVariableGet("FAG_last_h") > 0.5);
   g_TW = g_horiz ? 2 * PW : PW;
   bool own = GlobalVariableCheck(g_gv + "_x") && GlobalVariableCheck(g_gv + "_y");
   bool last = GlobalVariableCheck("FAG_last_x") && GlobalVariableCheck("FAG_last_y");
   if(own || last)
     {
      g_px = (int)GlobalVariableGet(own ? g_gv + "_x" : "FAG_last_x");
      g_py = (int)GlobalVariableGet(own ? g_gv + "_y" : "FAG_last_y");
      int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      if(g_px < 0 || g_py < 0 || g_px > cw - S(40) || g_py > ch - S(40))
         DefaultPos();                                  // position sauvegardée hors graphique
      else
         ClampPos();
     }
   else
      DefaultPos();
  }

// Cadre léger déplacé pendant le glissement : le panneau complet se pose au relâchement
void GhostCreate()
  {
   string n = PFX + "ghost";
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, (int)ObjectGetInteger(0, PFX + "bg", OBJPROP_XSIZE));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, (int)ObjectGetInteger(0, PFX + "bg", OBJPROP_YSIZE));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C_HEAD_DRAG);
   ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, n, OBJPROP_COLOR, C_T1);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_ZORDER, 999);
  }

// Mise à jour forcée (bouton M) : resynchronise les séries et reconstruit le panneau
void HardRefresh()
  {
   double slKeep = EditPrice("esl"), tpKeep = EditPrice("etp"), enKeep = EditPrice("een");
   for(int i = 0; i < 28; i++)
     {
      if(!g_p[i].exists)
         continue;
      MqlRates tmp[];
      CopyRates(g_p[i].sym, PERIOD_M5, 0, 2, tmp);   // réveille la série après une mise en veille
      g_p[i].refOk = false;
     }
   ObjectsDeleteAll(0, PFX);
   g_objN = 0;
   ArrayFree(g_objName);
   ArrayFree(g_objRX);
   ArrayFree(g_objRY);
   ArrayFree(g_objUsed);
   ArrayFree(g_objHidden);
   Compute();
   Draw();
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(slKeep > 0)
      ObjectSetString(0, PFX + "esl", OBJPROP_TEXT, DoubleToString(slKeep, dg));
   if(tpKeep > 0)
      ObjectSetString(0, PFX + "etp", OBJPROP_TEXT, DoubleToString(tpKeep, dg));
   if(enKeep > 0)
      ObjectSetString(0, PFX + "een", OBJPROP_TEXT, DoubleToString(enKeep, dg));
   ChartRedraw();
  }

// Garde-fou : si MT5 rate le relâchement du clic, on libère le glissement
void DragWatchdog()
  {
   if(g_drag && NowMs() - g_lastMouseMs > 1500)
     {
      g_drag = false;
      g_prevLeft = false;
      ObjectDelete(0, PFX + "ghost");
      ChartSetInteger(0, CHART_MOUSE_SCROLL, g_prevScroll);
      if(g_dragMoved)
        {
         MoveAll();
         SavePos();
        }
      ChartRedraw();
     }
  }

void HandleMouse(const int mx, const int my, const uint flags)
  {
   bool left = ((flags & 1) == 1);
   g_lastMouseMs = NowMs();
   if(left && !g_prevLeft && !g_drag && !InpPanelLocked)
     {
      // appui : le glissement ne démarre que sur l'en-tête, hors boutons « - » et « reset »
      double dx = (mx - g_px) / g_k, dy = (my - g_py) / g_k;
      bool inHeader = (dx >= 0 && dx <= g_TW && dy >= 0 && dy <= 42);
      bool onButtons = (dx >= 257 + (g_TW - PW) && dy >= 3 && dy <= 25);
      if(inHeader && !onButtons)
        {
         g_drag = true;
         g_dragMoved = false;
         g_dragDX = mx - g_px;
         g_dragDY = my - g_py;
         ChartSetInteger(0, CHART_MOUSE_SCROLL, false);   // le graphique ne doit pas bouger
         GhostCreate();
         ChartRedraw();
        }
     }
   else if(left && g_drag)
     {
      ulong nowm = NowMs();
      if(nowm - g_lastMoveMs < 15)                     // pas plus de ~60 déplacements par seconde
        {
         g_prevLeft = left;
         return;
        }
      g_lastMoveMs = nowm;
      int nx = mx - g_dragDX, ny = my - g_dragDY;
      int ox = g_px, oy = g_py;
      g_px = nx;
      g_py = ny;
      ClampPos();
      if(g_px != ox || g_py != oy)
        {
         g_dragMoved = true;
         ObjectSetInteger(0, PFX + "ghost", OBJPROP_XDISTANCE, g_px);
         ObjectSetInteger(0, PFX + "ghost", OBJPROP_YDISTANCE, g_py);
         ChartRedraw();
        }
     }
   else if(!left && g_drag)
     {
      g_drag = false;
      ObjectDelete(0, PFX + "ghost");
      ChartSetInteger(0, CHART_MOUSE_SCROLL, g_prevScroll);
      if(g_dragMoved)
        {
         g_px = mx - g_dragDX;                       // position finale exacte au relâchement
         g_py = my - g_dragDY;
         ClampPos();
         MoveAll();
         SavePos();
         g_ignoreClickUntil = NowMs() + 400;
        }
      Draw();
     }
   g_prevLeft = left;
  }

//==================================================================
//  PANNEAU : dessin complet (lit les données du moteur, ne calcule rien)
//==================================================================
void Draw()
  {
   BeginPass();
   GateEval e;
   EvalPair(g_chartPair, e);
   ulong ms = NowMs();
   bool full = !g_collapsed;

   color frame    = g_drag ? C_FRAME_DRAG : C_CTL;
   color headBg   = g_drag ? C_HEAD_DRAG : C_HEAD;
   color headLine = g_drag ? C_LINE_DRAG : C_LINE;
   color grip     = g_drag ? C_T1 : (InpPanelLocked ? C_GRIP_OFF : C_T3);

   g_cx = 0;
   g_TW = (g_horiz && full) ? 2 * PW : PW;
   int off = g_TW - PW;                                // boutons de l'en-tête toujours à droite
   int colH0 = 0, colH1 = 0, colH2 = 0;
   //--- fond général (créé en premier : il reste derrière tout le reste)
   Rect("bg", 0, 0, g_TW, g_H, C_BG, frame);

   //--- ① EN-TÊTE
   Rect("hd", 1, 1, g_TW - 2, 41, headBg, headBg);
   Rect("hdl", 1, 42, g_TW - 2, 1, headLine, headLine);
   Text("grip", 5, 3, G_GRIP, grip, FONT_SYM, 10);
   Text("title", 24, 6, "FOREXAVERAGE GATE", C_T1, FONT_BOLD, 8);
   int bx = 24 + TW("FOREXAVERAGE GATE", FONT_BOLD, 8) + 6;
   if(g_trading)
      PillL("mode", bx, 7, 13, "TRADING ON", headBg, C_BULL, C_BULL, FONT_BOLD, 7);
   else
      PillL("mode", bx, 7, 13, "MODE LECTURE", C_LINE, C_OFF_INK, C_T1, FONT_BOLD, 7);
   if(InpPanelLocked)
     {
      Rect("lk2", 296 - 24 + off, 7, 5, 6, headBg, C_WARN);      // anse du cadenas
      Rect("lk1", 294 - 24 + off, 11, 9, 7, C_WARN, C_WARN);     // corps du cadenas
     }
   Btn("bhor", 261 + off, 5, 20, 18, g_horiz ? "V" : "H", headBg, C_T2, C_CTL, FONT_BOLD, 9);
   Btn("bmaj", 285 + off, 5, 20, 18, "M", headBg, C_T2, C_CTL, FONT_BOLD, 9);
   Btn("bcol", 309 + off, 5, 20, 18, g_collapsed ? "+" : "-", headBg, C_T2, C_CTL, FONT_BOLD, 9);
   Btn("brst", 333 + off, 5, 20, 18, G_RESET, headBg, C_T2, C_CTL, FONT_SYM, 9);

   string refTxt = (InpRefMode == REF_COURTIER ? "réf. ouv. courtier " : "réf. ") +
                   TimeToString(ServerToBenin(g_refTime), TIME_MINUTES) + " " + G_DOT + " " +
                   TimeToString(BeninNow(), TIME_MINUTES) + " Bénin";
   if(!InpDuelMode && !TradeHourOK())
      refTxt += " " + G_DOT + " trade dès " + IntegerToString(InpTradeFromH) + "h";
   Text("ref", 24, 25, refTxt, C_T2, FONT_NUM, 7);
   if(g_dataOk)
      Text("fresh", 354 + off, 25, G_OK + " données fraîches", C_BULL, FONT_SYM, 7, ANCHOR_RIGHT_UPPER);
   else
     {
      string ft = G_WARN + " ";
      if(!g_ready)
         ft += "données incomplètes";
      else if(g_marketClosed)
         ft += "marché fermé";
      else
         ft += "périmées " + G_DOT + " " + AgeTxt(g_oldestAge);
      PillR("freshw", 354 + off, 25, 14, ft, C_WARN_BG, C_WARN_BG, C_WARN, FONT_SYM, 7);
     }

   int y = 43;

   if(full)
     {
      //--- ② CLASSEMENT EN DIRECT
      Text("rk_t", 6, y + 3, "CLASSEMENT EN DIRECT", C_T3, FONT_BOLD, 7);
      if(g_dataOk)
         Text("rk_n", 354, y + 3, "x/7 " + G_DOT + " var. moy. depuis réf.", C_T3, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
      else
         Text("rk_n", 354, y + 3, G_WARN + " figé " + (g_lastFresh > 0 ? TimeToString(ServerToBenin(g_lastFresh), TIME_SECONDS) : "--:--:--"),
              C_WARN, FONT_SYM, 7, ANCHOR_RIGHT_UPPER);
      for(int r = 0; r < 8; r++)
        {
         string k = "row" + IntegerToString(r);
         int ry = ROW_Y0 + ROW_H * r;
         int c = g_ready ? g_order[r] : r;
         color rowBg = C_BG, ccyCol = C_T1;
         string tag = "";
         bool tagFull = false;
         color tagCol = C_BULL, tagInk = C_BULL_INK;
         if(g_ready)
           {
            if(r == 0)
              {
               tag = "FORTE n°1";
               tagFull = true;
               rowBg = C_BULL_BG;
               ccyCol = C_BULL;
              }
            else if(r == 1)
               tag = "FORTE n°2";
            else if(r == 6)
              {
               tag = "FAIBLE n°2";
               tagCol = C_BEAR;
               rowBg = C_BEAR2_BG;
               ccyCol = C_BEAR;
              }
            else if(r == 7)
              {
               tag = "FAIBLE n°1";
               tagFull = true;
               tagCol = C_BEAR;
               tagInk = C_BEAR_INK;
               rowBg = C_BEAR_BG;
               ccyCol = C_BEAR;
              }
            if(g_flashUntil[c] > ms)
               rowBg = C_HEAD_DRAG;                    // la ligne s'éclaircit quand le rang change
           }
         Rect(k + "_bg", 1, ry, PW - 2, ROW_H, rowBg, rowBg);
         Text(k + "_rk", 16, ry, IntegerToString(r + 1), C_T3, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
         if(g_ready && g_arrowUntil[c] > ms)
            Text(k + "_ar", 25, ry + 2, g_arrow[c] > 0 ? G_UP : G_DN, g_arrow[c] > 0 ? C_BULL : C_BEAR, FONT_SYM, 6, ANCHOR_UPPER);
         Text(k + "_cc", 35, ry, CCY[c], ccyCol, FONT_NUMB, 8);
         if(g_ready && c == g_sel)
            Rect(k + "_ul", 35, ry + 13, 22, 1, ccyCol, ccyCol);   // devise sélectionnée
         if(g_ready)
           {
            Text(k + "_sc", 92, ry, IntegerToString(g_wins[c]) + "/7", C_T1, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
            Text(k + "_pc", 149, ry, Pct(g_avg[c]), g_dataOk ? SignColor(g_avg[c]) : C_T3, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
            Rect(k + "_ax", 184, ry + 2, 1, 10, C_CTL, C_CTL);
            int bw = (int)MathRound(MathMin(1.0, MathAbs(g_avg[c]) / BAR_FULL) * BAR_HALF);
            if(bw > 0)
              {
               if(g_avg[c] >= 0)
                  Rect(k + "_br", 185, ry + 4, bw, 6, C_BULL, C_BULL);
               else
                  Rect(k + "_br", 184 - bw, ry + 4, bw, 6, C_BEAR, C_BEAR);
              }
            if(tag != "")
              {
               if(tagFull)
                  PillR(k + "_tg", 354, ry + 1, 12, tag, tagCol, tagCol, tagInk, FONT_BOLD, 7);
               else
                  PillR(k + "_tg", 354, ry + 1, 12, tag, rowBg, tagCol, tagCol, FONT_BOLD, 7);
              }
           }
         else
            Text(k + "_sc", 92, ry, "-", C_T3, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
        }
      y = ROW_Y0 + ROW_H * 8 + 4;                       // 175
      if(g_horiz && full)
        {
         colH0 = y;                                      // colonne 2 : verdict, boutons, lot, lecture, SL / TP
         g_cx = PW;
         y = 43;
        }
      if(!g_horiz)
        {
      Rect("sep1", 1, y, PW - 2, 1, C_LINE, C_LINE);
      y += 1;

      //--- ③ DUELS
      Text("du_t", 6, y + 3, "DUELS", C_T3, FONT_BOLD, 7);
      if(g_ready)
        {
         int f1 = g_order[0], f2 = g_order[1], w1 = g_order[7], w2 = g_order[6];
         bool tenu = (g_wins[f1] >= 6 && g_wins[w1] <= 1);
         string scores = CCY[f1] + " " + IntegerToString(g_wins[f1]) + "/7 " + G_DOT + " " +
                         CCY[w1] + " " + IntegerToString(g_wins[w1]) + "/7 " + G_DOT + " " +
                         CCY[w2] + " " + IntegerToString(g_wins[w2]) + "/7";
         if(!g_dataOk)
            Text("du_s", 354, y + 2, G_WARN + " non fiable " + G_DOT + " " + IntegerToString(g_validPairs) + "/28 paires", C_WARN, FONT_SYM, 8, ANCHOR_RIGHT_UPPER);
         else if(tenu)
            Text("du_s", 354, y + 2, G_OK + " tenu " + G_DOT + " " + scores, C_BULL, FONT_SYM, 8, ANCHOR_RIGHT_UPPER);
         else
            Text("du_s", 354, y + 2, G_WARN + " non tenu " + G_DOT + " " + scores, C_WARN, FONT_SYM, 8, ANCHOR_RIGHT_UPPER);
         // duel entre les deux fortes
         int ip = g_pi[f1][f2];
         int dy1 = y + 16;
         Text("du1_k", 6, dy1, "Fortes", C_T2, FONT_TXT, 8);
         Text("du1_p", 52, dy1, g_p[ip].name, C_T1, FONT_NUMB, 8);
         Text("du1_v", 154, dy1, Pct(g_p[ip].pct), SignColor(g_p[ip].pct), FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
         Text("du1_r", 354, dy1, G_OK + " " + CCY[f1] + (g_swapStrong ? " prend la n°1 (duel direct)" : " garde la n°1"),
              g_swapStrong ? C_WARN : C_BULL, FONT_SYM, 8, ANCHOR_RIGHT_UPPER);
         // duel entre les deux faibles : celle qui perd est la n°1
         ip = g_pi[w1][w2];
         int dy2 = y + 30;
         Text("du2_k", 6, dy2, "Faibles", C_T2, FONT_TXT, 8);
         Text("du2_p", 52, dy2, g_p[ip].name, C_T1, FONT_NUMB, 8);
         Text("du2_v", 154, dy2, Pct(g_p[ip].pct), SignColor(g_p[ip].pct), FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
         Text("du2_r", 354, dy2, G_OK + " " + CCY[w1] + (g_swapWeak ? " devient faible n°1 (duel direct)" : " reste faible n°1"),
              g_swapWeak ? C_WARN : C_BULL, FONT_SYM, 8, ANCHOR_RIGHT_UPPER);
        }
      else
         Text("du_s", 354, y + 2, G_WARN + " en attente des 28 paires", C_WARN, FONT_SYM, 8, ANCHOR_RIGHT_UPPER);
      y += 3 + 13 + 28 + 4;                             // 224
      Rect("sep2", 1, y, PW - 2, 1, C_LINE, C_LINE);
      y += 1;

      //--- ④ DÉTAIL DE LA DEVISE SÉLECTIONNÉE
      string dt = "DÉTAIL";
      if(g_ready && g_sel >= 0)
         dt += " " + G_DOT + " " + CCY[g_sel] + " " + IntegerToString(g_wins[g_sel]) + "/7";
      Text("de_t", 6, y + 3, dt, C_T3, FONT_BOLD, 7);
      Text("de_n", 354, y + 3, "var. " + G_DOT + " spread (pips) " + G_DOT + " duel", C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
      if(g_ready && g_sel >= 0)
        {
         int item = 0;
         for(int o = 0; o < 8; o++)
           {
            if(o == g_sel)
               continue;
            int ip2 = g_pi[g_sel][o];
            string k2 = "de" + IntegerToString(item);
            int x0 = (item % 2 == 0) ? 6 : 187;
            int cy = y + 16 + 13 * (item / 2);
            bool won = (SignedPct(g_sel, o) > 0);
            bool sprHigh = (g_p[ip2].sprPips > InpSpreadWarnPips);
            Text(k2 + "_p", x0, cy, g_p[ip2].name, C_T1, FONT_NUM, 8);
            Text(k2 + "_v", x0 + 119, cy, Pct(g_p[ip2].pct), SignColor(g_p[ip2].pct), FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
            Rect(k2 + "_sb", x0 + 123, cy + 1, 28, 12, sprHigh ? C_WARN_BG : C_BG, sprHigh ? C_WARN_BG : C_BG);
            Text(k2 + "_s", x0 + 150, cy + 1, Num(g_p[ip2].sprPips, 1), sprHigh ? C_WARN : C_T2, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
            Text(k2 + "_m", x0 + 161, cy, won ? G_OK : G_KO, won ? C_BULL : C_BEAR, FONT_SYM, 7, ANCHOR_UPPER);
            item++;
           }
        }
      y += 3 + 13 + 52 + 4;                             // 297
      Rect("sep3", 1, y, PW - 2, 1, C_LINE, C_LINE);
      y += 1;

      //--- ⑤ PAIRE DU GRAPHIQUE
      Text("gr_t", 6, y + 9, "GRAPHIQUE", C_T3, FONT_BOLD, 7);
      int gx = 6 + TW("GRAPHIQUE", FONT_BOLD, 7) + 6;
      string symTxt = e.inPairs ? g_p[g_chartPair].name : _Symbol;
      Text("gr_s", gx, y + 4, symTxt, C_T1, FONT_NUMB, 10);
      gx += TW(symTxt, FONT_NUMB, 10) + 6;
      if(e.inPairs && g_p[g_chartPair].refOk && g_p[g_chartPair].hasTick)
        {
         double pv = g_p[g_chartPair].pct;
         Text("gr_v", gx, y + 6, Pct(pv), SignColor(pv), FONT_NUM, 9);
         gx += TW(Pct(pv), FONT_NUM, 9) + 6;
         bool sh = (g_p[g_chartPair].sprPips > InpSpreadWarnPips);
         string st = "spr " + Num(g_p[g_chartPair].sprPips, 1);
         Rect("gr_pb", gx - 2, y + 7, TW(st, FONT_NUM, 7) + 5, 13, sh ? C_WARN_BG : C_BG, sh ? C_WARN_BG : C_BG);
         Text("gr_p", gx, y + 8, st, sh ? C_WARN : C_T2, FONT_NUM, 7);
        }
      // pastilles « cas » et « sens » à droite
      int pr = 354;
      if(e.cas > 0)
         pr -= PillR("gr_c", pr, y + 6, 15, CasLabel(e.cas), C_BG, C_T1, C_T1, FONT_NUMB, 8) + 4;
      else
         pr -= PillR("gr_c", pr, y + 6, 15, "HORS GRILLE", C_BG, C_WARN, C_WARN, FONT_NUMB, 8) + 4;
      if(e.side > 0)
         PillR("gr_d", pr, y + 6, 15, "ACHAT " + G_UP, C_BULL, C_BULL, C_BULL_INK, FONT_SYM, 8);
      else if(e.side < 0)
         PillR("gr_d", pr, y + 6, 15, "VENTE " + G_DN, C_BEAR, C_BEAR, C_BEAR_INK, FONT_SYM, 8);
      else
         PillR("gr_d", pr, y + 6, 15, "SENS -", C_BG, C_CTL, C_T3, FONT_NUMB, 8);

      // règles testées : 1 = ok, 0 = refus, -1 = sans objet
      int rs[6];
      string rt[6];
      if(e.cas > 0)
        {
         rs[0] = 1;
         rt[0] = "grille : " + CasLabel(e.cas);
         rs[1] = 1;
         rt[1] = (e.side > 0) ? "sens : ACHAT (" + CCY[e.strong] + " en base)" : "sens : VENTE (" + CCY[e.strong] + " en cotation)";
         rs[2] = e.tenu ? 1 : (InpRequireDuelTenu ? 0 : -1);
         rt[2] = e.tenu ? "duel tenu" : "duel non tenu";
        }
      else
        {
         rs[0] = 0;
         if(e.inPairs && g_ready)
            rt[0] = "grille : " + CCY[g_p[g_chartPair].b] + " " + IntegerToString(g_wins[g_p[g_chartPair].b]) + "/7 " + G_X + " " +
                    CCY[g_p[g_chartPair].q] + " " + IntegerToString(g_wins[g_p[g_chartPair].q]) + "/7";
         else
            rt[0] = e.inPairs ? "grille : en attente" : "grille : hors des 28 paires";
         rs[1] = -1;
         rt[1] = "sens : sans objet";
         bool gt = (g_ready && g_wins[g_order[0]] >= 6 && g_wins[g_order[7]] <= 1);
         rs[2] = gt ? 1 : -1;
         rt[2] = gt ? "duel tenu" : "duel non tenu";
        }
      rs[3] = g_dataOk ? 1 : 0;
      rt[3] = g_dataOk ? "données fraîches" : (g_dataShort == "" ? "données indisponibles" : g_dataShort);
      rs[4] = (e.align == ALIGN_OK) ? 1 : (e.align == ALIGN_KO && InpRequireAlignment ? 0 : -1);
      rt[4] = (e.align == ALIGN_OK) ? "4 UT : alignées" : (e.align == ALIGN_KO ? "4 UT : non alignées" : "4 UT : non vérifié");
      rs[5] = g_trading ? 1 : -1;
      rt[5] = g_trading ? "TRADING ON" : "TRADING OFF";
      for(int u = 0; u < 6; u++)
        {
         string k3 = "ru" + IntegerToString(u);
         int x0 = (u % 2 == 0) ? 6 : 185;
         int cy = y + 25 + 13 * (u / 2);
         string mk = (rs[u] == 1) ? G_OK : (rs[u] == 0 ? G_KO : "-");
         color mc = (rs[u] == 1) ? C_BULL : (rs[u] == 0 ? C_WARN : C_T3);
         color tc = (rs[u] == 1) ? C_T1 : (rs[u] == 0 ? C_WARN : C_T2);
         Text(k3 + "_m", x0 + 5, cy, mk, mc, FONT_SYM, 7, ANCHOR_UPPER);
         Text(k3 + "_t", x0 + 14, cy, rt[u], tc, FONT_TXT, 7);
        }
      y += 4 + 18 + 3 + 39 + 4;                         // 366
      Rect("sep4", 1, y, PW - 2, 1, C_LINE, C_LINE);
      y += 1;
        }
     }

   //--- ⑥ VERDICT
   int vk = 2;                                         // 0 achat, 1 vente, 2 refus, 3 lecture
   string vMark = G_KO, vMain = "", vSub = "";
   string casU = CasLabel(e.cas);
   if(e.ses && e.cas > 0)
      casU += " SESSION";                           // v1.37 : validée par le duel de session
   string symU = e.inPairs ? g_p[g_chartPair].name : _Symbol;
   if(!e.inPairs)
     {
      vMain = "REFUSÉ " + G_DOT + " PAIRE HORS DES 28";
      vSub = _Symbol + " n'est pas une des 28 paires de devises";
     }
   else if(!g_ready)
     {
      vMain = "REFUSÉ " + G_DOT + " DONNÉES INDISPONIBLES";
      vSub = g_dataLong;
     }
   else if(!g_dataOk)
     {
      vMain = g_marketClosed ? "REFUSÉ " + G_DOT + " MARCHÉ FERMÉ" : "REFUSÉ " + G_DOT + " DONNÉES PÉRIMÉES";
      vSub = g_dataLong;
     }
   else if(e.cas == 0)
     {
      vMain = "REFUSÉ " + G_DOT + " HORS GRILLE";
      vSub = symU + " n'est ni 1" + G_X + "1, ni 1" + G_X + "2, ni 2" + G_X + "1" + (InpAllow2x2 ? ", ni 2" + G_X + "2" : "") + " " + G_ARROW + " valides : " + ValidPairsTxt();
     }
   else if(InpRequireDuelTenu && !e.tenu)
     {
      vMain = "REFUSÉ " + G_DOT + " DUEL NON TENU";
      vSub = CCY[e.strong] + " " + IntegerToString(g_wins[e.strong]) + "/7 " + G_DOT + " " + CCY[e.weak] + " " +
             IntegerToString(g_wins[e.weak]) + "/7 (requis : 6/7 et 1/7)";
      if(e.ses)
         vSub = "Duel de session " + SesName() + " non tenu (requis : 6/7 et 1/7)";
     }
   else if(InpRequireAlignment && e.align == ALIGN_KO)
     {
      vMain = "REFUSÉ " + G_DOT + " 4 UT NON ALIGNÉES";
      vSub = "L'alignement M5, M15, H1, H4 n'est pas réuni";
     }
   else
     {
      string sideU = (e.side > 0) ? "ACHAT" : "VENTE";
      string detail = CCY[e.strong] + ((e.cas == 3 || e.cas == 4) ? " forte n°2 " : " forte n°1 ") + G_X + " " + CCY[e.weak] +
                      ((e.cas == 2 || e.cas == 4) ? " faible n°2" : " faible n°1") +
                      (e.tenu ? " " + G_DOT + " duel tenu" : " " + G_DOT + " duel non tenu");
      if(e.ses)
         detail = "duel de session " + SesName() + " " + G_DOT + " " + detail;
      if(!g_trading)
        {
         vk = 3;
         vMark = G_READ;
         vMain = "LECTURE " + G_DOT + " " + casU + " " + symU + " " + sideU + " VALIDE";
         vSub = "Trading désactivé : aucun ordre ne sera envoyé";
        }
      else
        {
         vk = (e.side > 0) ? 0 : 1;
         vMark = G_OK;
         vMain = casU + " " + G_DOT + " " + symU + " " + G_DOT + " " + sideU + (e.side > 0 ? " AUTORISÉ" : " AUTORISÉE");
         vSub = detail;
        }
     }
   color vBg = C_WARN_BG, vLine = C_WARN, vCol = C_WARN;
   if(vk == 0)
     {
      vBg = C_BULL_BG;
      vLine = C_BULL;
      vCol = C_BULL;
     }
   else if(vk == 1)
     {
      vBg = C_BEAR_BG;
      vLine = C_BEAR;
      vCol = C_BEAR_TXT;
     }
   else if(vk == 3)
     {
      vBg = C_READ_BG;
      vLine = C_READ_LINE;
      vCol = C_T1;
     }
   color subCol = C_SUB;
   if(g_msg != "" && g_msgUntil > ms)                   // résultat du dernier clic, affiché 10 s
     {
      vSub = g_msg;
      subCol = g_msgBad ? C_WARN : C_BULL;
     }
   Rect("vd_b", 6, y + 6, PW - 12, 43, vBg, vLine);
   Text("vd_k", 14, y + 10, vMark, vCol, FONT_SYM, 11);
   Text("vd_m", 14 + TW(vMark, FONT_SYM, 11) + 5, y + 10, vMain, vCol, FONT_BOLD, 11);
   Text("vd_s", 14, y + 31, Fit(vSub, FONT_SYM, 7, PW - 28), subCol, FONT_SYM, 7);
   y += 54;

   //--- ⑦ ZONE D'ACTION
   double sl = EditPrice("esl");
   double lotShown = 0;
   string lotWhy = "";
   LimitPlan PR;
   PR.ok = false;
   if(InpLimitOrders && e.side != 0)
      MakeLimit(_Symbol, e.side, sl, EditPrice("etp"), PR);
   bool lotOk = InpLimitOrders ? PR.ok : (e.side != 0 && CalcLot(e.side, sl, lotShown, lotWhy));
   if(InpLimitOrders && PR.ok)
      lotShown = PR.lot;
   bool canBuy  = (e.valid && e.side > 0 && g_trading) || (InpRiskMode && g_trading);   // v1.35 : mode risque, les deux sens
   bool canSell = (e.valid && e.side < 0 && g_trading) || (InpRiskMode && g_trading);
   string why = "";
   if(!e.inPairs)
      why = G_KO + " paire hors des 28";
   else if(!g_dataOk)
      why = g_marketClosed ? G_KO + " marché fermé" : G_KO + " données périmées";
   else if(e.cas == 0)
      why = G_KO + " paire hors grille";
   else if(InpRequireDuelTenu && !e.tenu)
      why = G_KO + " duel non tenu";
   else if(InpRequireAlignment && e.align == ALIGN_KO)
      why = G_KO + " 4 UT non alignées";
   else if(!g_trading)
      why = G_KO + " mode lecture";
   string buyNote = why, sellNote = why;
   color buyNoteC = C_NOTE, sellNoteC = C_NOTE;
   if(InpRiskMode)                                  // v1.35 : le Gate gère le risque, il ne bloque plus
     {
      string rn = g_trading ? "risque " + DoubleToString(InpRiskPercent, 2) + " % " + G_DOT + " SL vide = zone ou 1,5 ATR" : G_KO + " mode lecture";
      buyNote = rn;
      sellNote = rn;
      buyNoteC = g_trading ? C_T2 : C_NOTE;
      sellNoteC = buyNoteC;
     }
   else if(why == "")
     {
      string ready = InpLimitOrders ? (PR.ok ? "limite " + PR.lvlName + " " + DoubleToString(PR.lvl, (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS)) : G_KO + " " + PR.why)
                                    : (InpDuelMode ? "duel OK " + G_DOT + " Entrée vide = marché, prix = en attente"
                                    : (InpZoneOnly && InpEntOn ? "zone verte : tape Entrée (vide = prix actuel)"
                                                               : (lotOk ? "prêt " + G_DOT + " ordre au marché" : "saisir le SL (prix)")));
      color readyC = (lotOk || InpDuelMode || (InpZoneOnly && InpEntOn)) ? C_T2 : C_WARN;
      if(e.side > 0)
        {
         buyNote = ready;
         buyNoteC = readyC;
         sellNote = G_KO + " sens contraire au duel";
        }
      else
        {
         sellNote = ready;
         sellNoteC = readyC;
         buyNote = G_KO + " sens contraire au duel";
        }
     }
   if(canBuy)
      Btn("bbuy", 6, y, 171, 34, (InpLimitOrders ? "ACHAT LIMITE " : "ACHAT ") + G_UP, C_BULL, C_BULL_INK, C_BULL, FONT_SYM, 10);
   else
      Btn("bbuy", 6, y, 171, 34, (InpLimitOrders ? "ACHAT LIMITE " : "ACHAT ") + G_UP, C_OFF, C_OFF_INK, C_LINE, FONT_SYM, 10);
   if(canSell)
      Btn("bsell", 183, y, 171, 34, (InpLimitOrders ? "VENTE LIMITE " : "VENTE ") + G_DN, C_BEAR, C_BEAR_INK, C_BEAR, FONT_SYM, 10);
   else
      Btn("bsell", 183, y, 171, 34, (InpLimitOrders ? "VENTE LIMITE " : "VENTE ") + G_DN, C_OFF, C_OFF_INK, C_LINE, FONT_SYM, 10);
   Text("bbuy_n", 91, y + 36, buyNote, buyNoteC, FONT_SYM, 7, ANCHOR_UPPER);
   Text("bsell_n", 268, y + 36, sellNote, sellNoteC, FONT_SYM, 7, ANCHOR_UPPER);
   y += 48;

   if(full)
     {
      y += 5;
      Text("lot_k", 6, y + 3, "Lot", C_T2, FONT_TXT, 8);
      int lx = 6 + TW("Lot", FONT_TXT, 8) + 4;
      string lotTxt = lotOk ? Num(lotShown, 2) : "-";
      Text("lot_v", lx, y + 3, lotTxt, C_T1, FONT_NUMB, 8);
      lx += TW(lotTxt, FONT_NUMB, 8) + 10;
      Text("rsk_k", lx, y + 3, "Risque", C_T2, FONT_TXT, 8);
      lx += TW("Risque", FONT_TXT, 8) + 4;
      Text("rsk_v", lx, y + 3, Num(InpRiskPercent, 2) + " %", C_T1, FONT_NUMB, 8);
      if(g_trading)
         Btn("btrd", 258, y + 1, 96, 18, G_SQ + " TRADING ON", C_BULL_BG, C_BULL, C_BULL, FONT_SYM, 7);
      else
         Btn("btrd", 258, y + 1, 96, 18, G_SQ + " TRADING OFF", C_OFF, C_T2, C_CTL, FONT_SYM, 7);
      y += 25;
      if(InpLimitOrders && PR.ok)
        {
         Text("lim_v", 6, y + 2, Fit("Ordre : " + (e.side > 0 ? "ACHAT" : "VENTE") + " LIMITE " + LimitTxt(PR, _Symbol), FONT_SYM, 7, PW - 12), C_T1, FONT_SYM, 7);
         y += 16;
         Text("lim_t", 6, y + 2, Fit(TenueTxt(PR), FONT_SYM, 7, PW - 12), PR.chance >= 55 ? C_BULL : C_WARN, FONT_SYM, 7);
         y += 16;
        }
      if(InpLevelAlerts && e.side != 0)
        {
         LevelRead LR;
         ReadLevel(g_chartPair, e.strong, e.weak, e.side, LR);
         if(LR.ok)
           {
            int dgl = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
            double ppl = PipSz(_Symbol), al = AtrM15(_Symbol);
            Text("lr_t", 6, y + 2, "LECTURE DU NIVEAU " + G_DOT + " " + LR.name + " " + DoubleToString(LR.lvl, dgl)
                 + (LR.dist <= InpLevelArriveAtr ? "  " + G_DOT + " PRIX SUR LE NIVEAU" : "  " + G_DOT + " à " + Num(LR.dist * al / ppl, 1) + " p"),
                 LR.dist <= InpLevelArriveAtr ? C_WARN : C_T3, FONT_SYM, 7);
            y += 15;
            if(!g_horiz)
              {
            Text("lr_1", 6, y + 2, Fit((LR.conf > 0 ? G_OK : G_KO) + "  Niveau : " + (LR.conf > 0 ? IntegerToString(LR.conf) + " confluence" + (LR.conf > 1 ? "s" : "") + " (" + LR.confTxt + ")" : "seul, aucune confluence"), FONT_SYM, 8, PW - 12),
                 LR.conf > 0 ? C_BULL : C_T2, FONT_SYM, 8);
            y += 15;
            Text("lr_2", 6, y + 2, Fit((LR.div ? G_OK : G_KO) + "  Repli : " + (LR.div ? "divergence, le repli s'essouffle" : "pas de divergence"), FONT_SYM, 8, PW - 12),
                 LR.div ? C_BULL : C_T2, FONT_SYM, 8);
            y += 15;
            Text("lr_3", 6, y + 2, Fit((LR.iso ? G_OK : G_KO) + "  Famille : " + IntegerToString(LR.famBack) + "/" + IntegerToString(LR.famN) + " sœurs reculent aussi "
                 + (LR.iso ? "(repli de la paire seule)" : "(toute la famille recule)"), FONT_SYM, 8, PW - 12), LR.iso ? C_BULL : C_WARN, FONT_SYM, 8);
            y += 16;
              }
            Text("lr_v", 6, y + 2, Fit(G_ARROW + " " + LR.verdict, FONT_SYM, 8, PW - 12), LR.col, FONT_SYM, 8);
            y += 15;
            if(!g_horiz)
              {
            Text("lr_a", 6, y + 2, Fit(LR.act, FONT_SYM, 7, PW - 12), C_T2, FONT_SYM, 7);
            y += 14;
            Text("lr_b", 6, y + 2, Fit("Le niveau a cédé si clôture M15 au-delà de " + DoubleToString(LR.broken, dgl), FONT_SYM, 7, PW - 12), C_T3, FONT_SYM, 7);
            y += 18;
              }
            else
               y += 4;
           }
        }
      if(e.side != 0 && FadFresh())
        {
         for(int s2 = 0; s2 < 2; s2++)
           {
            string cn = CCY[s2 == 0 ? e.strong : e.weak];
            int lv = FadLevel(cn);
            Text("fd_" + IntegerToString(s2), 6, y + 2, Fit((lv == 2 ? "Attention · " : "") + FadLine(cn), FONT_SYM, 7, PW - 12),
                 lv == 2 ? C_BEAR_TXT : (lv == 1 ? C_WARN : (lv == -1 ? C_BULL : C_T3)), FONT_SYM, 7);
            y += 14;
           }
         y += 4;
        }
      Text("en_k", 6, y + 3, "Entrée", C_T2, FONT_TXT, 8);       // v1.33 : prix de la zone verte (vide = prix actuel)
      EditBox("een", 46, y, 96, 20);
      Text("sl_k", 148, y + 3, "SL", C_T2, FONT_TXT, 8);
      EditBox("esl", 164, y, 86, 20);
      Text("tp_k", 256, y + 3, "TP", C_T2, FONT_TXT, 8);
      EditBox("etp", 272, y, 82, 20);
      y += 26;

      //--- ⑧ PIED DE PAGE
      Rect("sep5", 1, y, PW - 2, 1, C_LINE, C_LINE);
      string f1t = "paires valides " + IntegerToString(g_validPairs) + "/28";
      Text("ft_1", 6, y + 2, f1t, g_validPairs == 28 ? C_T3 : C_WARN, FONT_NUM, 7);
      int fx = 6 + TW(f1t, FONT_NUM, 7) + 6;
      Text("ft_2", fx, y + 2, G_DOT + " plus vieux tick " + AgeTxt(g_oldestAge), g_dataOk ? C_T3 : C_WARN, FONT_NUM, 7);
      Text("ft_3", 354, y + 2, "calcul " + Num(g_calcMs, 1) + " ms", C_T3, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
      y += 16;
     }
   else
      y += 6;

   //--- hauteur finale et cadre
   int newH = MathMax(MathMax(y, colH2), MathMax(colH0, colH1)) + 1;
   g_cx = 0;
   if(g_horiz && full)
     {
      Rect("vs1", PW, 43, 1, newH - 44, C_LINE, C_LINE);
     }
   if(newH != g_H)
     {
      g_H = newH;
      ClampPos();
      ObjectSetInteger(0, PFX + "bg", OBJPROP_YSIZE, S(g_H));
      MoveAll();
     }
   EndPass();
   ChartRedraw();
  }

//==================================================================
//  ÉVÉNEMENTS
//==================================================================
//==================================================================
//  v1.32 · ENTRÉE SEMI-AUTOMATIQUE (demande de Bil, 01/12/2026)
//  - TU cliques sur une zone verte du graphique ;
//  - le Gate vérifie le duel avec le moteur de DEVISES (le même pour tous les outils) :
//    seulement 1×1, 1×2, 2×1, duel tenu, dans le sens du duel ;
//  - il prépare l'ordre SUR la zone cliquée (au marché si le prix y est, sinon limite au bord) ;
//  - stop au bord extérieur de la zone verte suivante derrière, TP au bord de la zone suivante devant ;
//  - tu CONFIRMES ; il envoie seulement si le Gate est en TRADING ON.
//  Il ne ferme JAMAIS une position : tu modifies stop et TP comme tu veux.
//  Ses ordres portent le magic du Gate : la GARDE ne les ferme pas.
//==================================================================
#define EPFX "FAGE_"
string E_CCY[8] = {"USD","EUR","GBP","JPY","AUD","NZD","CAD","CHF"};      // ordre de Devises
string E_PN[28] = {"EURUSD","GBPUSD","AUDUSD","NZDUSD","USDCAD","USDCHF","USDJPY",
                   "EURGBP","EURAUD","EURNZD","EURCAD","EURCHF","EURJPY","GBPAUD","GBPNZD","GBPCAD",
                   "GBPCHF","GBPJPY","AUDNZD","AUDCAD","AUDCHF","AUDJPY","NZDCAD","NZDCHF","NZDJPY",
                   "CADCHF","CADJPY","CHFJPY"};
string E_ZLV[17] = {"P", "R1", "S1", "R2", "S2", "R3", "S3", "Ouv", "H veille", "B veille", "Ouv sem",
                    "PWH", "PWL", "PMH", "PML", "Ouv mois", "Clôt mois"};

int    e_b = -1, e_q = -1;
string e_msg = "";
datetime e_msgT = 0;                              // v1.34 : la boîte d'entrée ne reste affichée que 20 s après un message
color  e_msgC = C'0xA7,0xAD,0xB7';
bool   ep_on = false, ep_market = false;
int    ep_kind = 0;                                // v1.35 : 0 au marché · 1 limite · 2 stop
int    ep_side = 0;
double ep_entry = 0, ep_sl = 0, ep_tp = 0, ep_lot = 0;
string ep_zone = "", ep_slz = "", ep_tpz = "", ep_cas = "";
double ep_risk = 0, ep_used = 0;                   // v1.38 : risque de cet ordre et risque déjà engagé (argent)
double ez_lo[], ez_hi[];
string ez_nm[];
int    ez_n = 0;
int    ed_wins[8], ed_rank[8];
string ed_why = "";
void   EntDraw();
void   EntSend();

double EntGV(const string k, const double def) { return GlobalVariableCheck(k) ? GlobalVariableGet(k) : def; }

double EntAdr20()
  {
   MqlRates d[];
   int n = CopyRates(_Symbol, PERIOD_D1, 1, 20, d);
   if(n < 10)
      return 0;
   double s = 0;
   for(int i = 0; i < n; i++)
      s += d[i].high - d[i].low;
   return s / n;
  }

bool EntReadDuel()
  {
   if(!GlobalVariableCheck("FAD_beat") || EntGV("FAD_ver", 0) < 107)
     {
      ed_why = "Devises (v1.07 ou plus) n'est pas lancé";
      return false;
     }
   long age = (long)(TimeLocal() - (datetime)(long)GlobalVariableGet("FAD_beat"));
   if(age < 0 || age > 60)
     {
      ed_why = "Devises ne répond plus depuis " + IntegerToString((int)age) + " s";
      return false;
     }
   if(EntGV("FAD_open", 1) < 0.5)
     {
      ed_why = "marché fermé";
      return false;
     }
   bool seen[8];
   ArrayInitialize(seen, false);
   int sum = 0;
   for(int c = 0; c < 8; c++)
     {
      ed_wins[c] = (int)EntGV("FAD_" + E_CCY[c] + "_wins", -1);
      if(ed_wins[c] < 0 || ed_wins[c] > 7)
        {
         ed_why = "données de Devises incomplètes";
         return false;
        }
      sum += ed_wins[c];
     }
   for(int k = 0; k < 8; k++)
     {
      int c = (int)EntGV("FAD_rank" + IntegerToString(k), -1);
      if(c < 0 || c > 7 || seen[c])
        {
         ed_why = "classement de Devises incomplet";
         return false;
        }
      seen[c] = true;
      ed_rank[k] = c;
     }
   if(sum > 28)
     {
      ed_why = "données de Devises incohérentes";
      return false;
     }
   return true;
  }

string EntPairTxt(const int a, const int b)
  {
   for(int p = 0; p < 28; p++)
      if(StringFind(E_PN[p], E_CCY[a]) >= 0 && StringFind(E_PN[p], E_CCY[b]) >= 0)
         return E_PN[p];
   return E_CCY[a] + E_CCY[b];
  }

bool EntPairCase(string &cas, int &side, string &why)
  {
   cas = "";
   side = 0;
   if(e_b < 0 || e_q < 0)
     {
      why = _Symbol + " n'est pas une des 28 paires";
      return false;
     }
   if(!EntReadDuel())
     {
      why = ed_why;
      return false;
     }
   int s1 = ed_rank[0], s2 = ed_rank[1], w1 = ed_rank[7], w2 = ed_rank[6];
   int st = -1, wk = -1;
   if((e_b == s1 && e_q == w1) || (e_q == s1 && e_b == w1))
     { cas = "1×1"; st = s1; wk = w1; }
   else if((e_b == s1 && e_q == w2) || (e_q == s1 && e_b == w2))
     { cas = "1×2"; st = s1; wk = w2; }
   else if((e_b == s2 && e_q == w1) || (e_q == s2 && e_b == w1))
     { cas = "2×1"; st = s2; wk = w1; }
   else if(InpAllow2x2 && ((e_b == s2 && e_q == w2) || (e_q == s2 && e_b == w2)))
     { cas = "2×2"; st = s2; wk = w2; }
   bool dayOk = (cas != "" && ed_wins[st] >= 6 && ed_wins[wk] <= 1);
   if(dayOk)
     {
      side = (st == e_b) ? 1 : -1;
      return true;
     }
   // v1.37 : repli sur le duel de session
   if(InpAcceptSession)
     {
      int sst, swk;
      bool stn;
      int cs = SesCase(E_CCY, e_b, e_q, sst, swk, stn);
      if(cs > 0 && stn)
        {
         string cl[5] = {"", "1×1", "1×2", "2×1", "2×2"};
         cas = cl[cs] + " session " + SesName();
         side = (sst == e_b) ? 1 : -1;
         return true;
        }
     }
   if(cas == "")
      why = _Symbol + " hors grille (jour et session) : jour " + EntPairTxt(s1, w1) + " · " + EntPairTxt(s1, w2) + " · " + EntPairTxt(s2, w1);
   else
      why = "duel non tenu (" + E_CCY[st] + " " + IntegerToString(ed_wins[st]) + "/7 · " + E_CCY[wk] + " " + IntegerToString(ed_wins[wk]) + "/7), ni en session";
   return false;
  }

void EntSortZones()
  {
   for(int x = 0; x < ez_n; x++)
      for(int y = x + 1; y < ez_n; y++)
         if(ez_lo[y] < ez_lo[x])
           {
            double t1 = ez_lo[x], t2 = ez_hi[x];
            string t3 = ez_nm[x];
            ez_lo[x] = ez_lo[y];
            ez_hi[x] = ez_hi[y];
            ez_nm[x] = ez_nm[y];
            ez_lo[y] = t1;
            ez_hi[y] = t2;
            ez_nm[y] = t3;
           }
  }

// zones vertes : celles dessinées par l'Analyste (FAAZ_g*), sinon le même calcul
void EntLoadZones()
  {
   ez_n = 0;
   ArrayResize(ez_lo, 0);
   ArrayResize(ez_hi, 0);
   ArrayResize(ez_nm, 0);
   for(int b = 0; b < 60; b++)
     {
      string n = "FAAZ_g" + IntegerToString(b);
      if(ObjectFind(0, n) < 0)
         break;
      double p1 = ObjectGetDouble(0, n, OBJPROP_PRICE, 0), p2 = ObjectGetDouble(0, n, OBJPROP_PRICE, 1);
      string t = "FAAZ_t" + IntegerToString(b);
      ArrayResize(ez_lo, ez_n + 1);
      ArrayResize(ez_hi, ez_n + 1);
      ArrayResize(ez_nm, ez_n + 1);
      ez_lo[ez_n] = MathMin(p1, p2);
      ez_hi[ez_n] = MathMax(p1, p2);
      ez_nm[ez_n] = (ObjectFind(0, t) >= 0) ? ObjectGetString(0, t, OBJPROP_TEXT) : "zone";
      ez_n++;
     }
   if(ez_n > 0)
     {
      EntSortZones();
      return;
     }
   FALSet fs;
   FAL_Get(_Symbol, fs);
   double a = AtrM15(_Symbol);
   if(!fs.dayOk || a <= 0)
      return;
   double L[17];
   L[0] = fs.P; L[1] = fs.R1; L[2] = fs.S1; L[3] = fs.R2; L[4] = fs.S2; L[5] = fs.R3; L[6] = fs.S3;
   L[7] = fs.Ouv; L[8] = fs.HV; L[9] = fs.BV; L[10] = fs.OuvSem;
   L[11] = fs.PWH; L[12] = fs.PWL; L[13] = fs.PMH; L[14] = fs.PML; L[15] = fs.OuvMois; L[16] = fs.PMC;
   double v[];
   string vn[];
   int nv = 0;
   for(int q = 0; q < 17; q++)
     {
      bool use = (q <= 6) ? InpEZPivots : (q == 8 || q == 9) ? InpEZVeille : (q == 7) ? InpEZOuvJour : (q == 10) ? InpEZOuvSem
                 : (q == 15) ? InpEZOuvMois : (q == 11 || q == 12) ? InpEZWeek : InpEZMonth;
      if(!use || !FAL_Valid(L[q]))
         continue;
      ArrayResize(v, nv + 1);
      ArrayResize(vn, nv + 1);
      v[nv] = L[q];
      vn[nv] = E_ZLV[q];
      nv++;
     }
   for(int x = 0; x < nv; x++)
      for(int y = x + 1; y < nv; y++)
         if(v[y] < v[x])
           {
            double tv = v[x];
            v[x] = v[y];
            v[y] = tv;
            string tn = vn[x];
            vn[x] = vn[y];
            vn[y] = tn;
           }
   double hw = InpEZHalf * a;
   for(int x = 0; x < nv; x++)
     {
      if(ez_n > 0 && v[x] - hw <= ez_hi[ez_n - 1])
        {
         ez_hi[ez_n - 1] = v[x] + hw;
         ez_nm[ez_n - 1] += " · " + vn[x];
         continue;
        }
      ArrayResize(ez_lo, ez_n + 1);
      ArrayResize(ez_hi, ez_n + 1);
      ArrayResize(ez_nm, ez_n + 1);
      ez_lo[ez_n] = v[x] - hw;
      ez_hi[ez_n] = v[x] + hw;
      ez_nm[ez_n] = vn[x];
      ez_n++;
     }
  }

int EntZoneAt(const double price)
  {
   for(int i = 0; i < ez_n; i++)
      if(price >= ez_lo[i] && price <= ez_hi[i])
         return i;
   return -1;
  }

bool EntCcyBusy(string &who)
  {
   who = "";
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      string s = PositionGetSymbol(i);
      if(StringFind(s, E_CCY[e_b]) >= 0 || StringFind(s, E_CCY[e_q]) >= 0)
        {
         who = "position ouverte sur " + s;
         return true;
        }
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0)
         continue;
      string s = OrderGetString(ORDER_SYMBOL);
      if(StringFind(s, E_CCY[e_b]) >= 0 || StringFind(s, E_CCY[e_q]) >= 0)
        {
         who = "ordre en attente sur " + s;
         return true;
        }
     }
   return false;
  }

//------------------------------------------------------------------
// v1.38 · CALCULATRICE DE RISQUE
// risque d'une position ou d'un ordre = perte si le stop est touché (prix d'entrée -> stop)
//------------------------------------------------------------------
double RiskOfTrade(const string sym, const bool buy, const double vol, const double entry, const double sl)
  {
   if(sl <= 0 || vol <= 0 || entry <= 0)
      return -1;                                        // pas de stop : risque inconnu
   double pf = 0;
   if(!OrderCalcProfit(buy ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, sym, vol, entry, sl, pf))
      return -1;
   return (pf < 0) ? -pf : 0;                           // stop au-delà de l'entrée (break-even) : 0
  }

// risque déjà engagé sur le compte ; nUnk = positions / ordres sans stop ; who = le premier sans stop
double OpenRisk(int &nUnk, string &who)
  {
   nUnk = 0;
   who = "";
   double tot = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      string s = PositionGetString(POSITION_SYMBOL);
      double r = RiskOfTrade(s, PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY, PositionGetDouble(POSITION_VOLUME),
                             PositionGetDouble(POSITION_PRICE_OPEN), PositionGetDouble(POSITION_SL));
      if(r < 0)
        { nUnk++; if(who == "") who = s; }
      else
         tot += r;
     }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0)
         continue;
      long ty = OrderGetInteger(ORDER_TYPE);
      bool buy = (ty == ORDER_TYPE_BUY_LIMIT || ty == ORDER_TYPE_BUY_STOP || ty == ORDER_TYPE_BUY_STOP_LIMIT);
      bool sell = (ty == ORDER_TYPE_SELL_LIMIT || ty == ORDER_TYPE_SELL_STOP || ty == ORDER_TYPE_SELL_STOP_LIMIT);
      if(!buy && !sell)
         continue;
      string s = OrderGetString(ORDER_SYMBOL);
      double r = RiskOfTrade(s, buy, OrderGetDouble(ORDER_VOLUME_CURRENT), OrderGetDouble(ORDER_PRICE_OPEN), OrderGetDouble(ORDER_SL));
      if(r < 0)
        { nUnk++; if(who == "") who = s; }
      else
         tot += r;
     }
   return tot;
  }

// risque permis pour le prochain trade (argent) : le plus petit entre le risque par trade et ce qui reste sous le plafond total
double RiskAllowed(string &why, double &used)
  {
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double per = bal * InpRiskPercent / 100.0;
   used = 0;
   why = "";
   if(InpMaxTotalRisk <= 0)
      return per;
   int nu;
   string who;
   used = OpenRisk(nu, who);
   if(nu > 0)
     {
      why = "position ou ordre SANS STOP sur " + who + " : risque inconnu, pose un stop";
      return 0;
     }
   double left = bal * InpMaxTotalRisk / 100.0 - used;
   if(left <= 0)
     {
      why = "plafond atteint : " + DoubleToString(used / bal * 100.0, 2) + " % déjà engagés sur " + DoubleToString(InpMaxTotalRisk, 2) + " %";
      return 0;
     }
   return MathMin(per, left);
  }

//------------------------------------------------------------------
// v1.38 · FERMETURE SÛRE : remplissage du bon symbole, plusieurs essais, vérification
//------------------------------------------------------------------
bool CloseTicketSure(const ulong tk)
  {
   if(!PositionSelectByTicket(tk))
      return true;                                      // déjà fermée
   string s = PositionGetString(POSITION_SYMBOL);
   g_trade.SetTypeFillingBySymbol(s);
   for(int a = 0; a < 5 && PositionSelectByTicket(tk); a++)
     {
      if(!g_trade.PositionClose(tk))
         Print("Gate : fermeture ", tk, " ", s, " refusée (", g_trade.ResultRetcode(), " ", g_trade.ResultRetcodeDescription(), "), nouvel essai");
      if(PositionSelectByTicket(tk))
         Sleep(250);
     }
   g_trade.SetTypeFillingBySymbol(_Symbol);
   return !PositionSelectByTicket(tk);
  }

bool DeleteOrderSure(const ulong ot)
  {
   for(int a = 0; a < 3; a++)
     {
      if(!OrderSelect(ot))
         return true;
      if(g_trade.OrderDelete(ot))
         return true;
      Sleep(200);
     }
   return !OrderSelect(ot);
  }

// sym = "" : tout le compte. Renvoie le nombre de positions coupées ; nFail = celles qui restent ouvertes
int CloseEverything(const string sym, int &nFail, int &nOrd)
  {
   nFail = 0;
   nOrd = 0;
   ulong tks[];
   int nt = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || (sym != "" && PositionGetString(POSITION_SYMBOL) != sym))
         continue;
      ArrayResize(tks, nt + 1);
      tks[nt++] = tk;
     }
   int n = 0;
   for(int i = 0; i < nt; i++)
     {
      if(CloseTicketSure(tks[i]))
         n++;
      else
         nFail++;
     }
   ulong ots[];
   int no = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong ot = OrderGetTicket(i);
      if(ot == 0 || (sym != "" && OrderGetString(ORDER_SYMBOL) != sym))
         continue;
      ArrayResize(ots, no + 1);
      ots[no++] = ot;
     }
   for(int i = 0; i < no; i++)
      if(DeleteOrderSure(ots[i]))
         nOrd++;
   return n;
  }

bool EntCalcLot(const int side, const double entry, const double sl, double &lot, string &why, const double riskMoney = -1)
  {
   lot = 0;
   double profit = 0;
   if(!OrderCalcProfit(side > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, _Symbol, 1.0, entry, sl, profit) || profit >= 0)
     {
      why = "calcul du risque impossible";
      return false;
     }
   double risk = (riskMoney >= 0) ? riskMoney : AccountInfoDouble(ACCOUNT_BALANCE) * InpRiskPercent / 100.0;
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP), mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN), mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0)
      step = 0.01;
   lot = MathFloor(risk / (-profit) / step) * step;
   if(lot < mn)
     {
      why = "lot trop petit pour ce risque (minimum " + DoubleToString(mn, 2) + ")";
      return false;
     }
   lot = NormalizeDouble(MathMin(lot, mx), 2);
   // v1.38 : contrôle final, le lot arrondi ne doit jamais dépasser le risque permis
   double chk = RiskOfTrade(_Symbol, side > 0, lot, entry, sl);
   while(chk > risk + 0.005 && lot - step >= mn)
     {
      lot = NormalizeDouble(lot - step, 2);
      chk = RiskOfTrade(_Symbol, side > 0, lot, entry, sl);
     }
   if(chk > risk + 0.005)
     {
      why = "même le lot minimum dépasse le risque permis";
      return false;
     }
   return true;
  }

void EntDraw();                                   // v1.33 : déclarée plus bas
void EntSay(const string m, const color c)
  {
   e_msg = m;
   e_msgC = c;
   e_msgT = TimeLocal();
   EntDraw();
  }

void EntPrepare(const double clickPrice, const bool typed = false, const double slIn = 0, const double tpIn = 0)
  {
   ep_on = false;
   string cas, why;
   int side;
   if(!EntPairCase(cas, side, why))
     {
      EntSay("Refus : " + why, C'0xF0,0x65,0x6A');
      return;
     }
   MqlDateTime bt;
   TimeToStruct(BeninNow(), bt);
   if(bt.hour < InpTradeFromH || bt.hour >= InpEntToHour)
     {
      EntSay("Refus : entrées de " + IntegerToString(InpTradeFromH) + "h à " + IntegerToString(InpEntToHour) + "h (Bénin)", C'0xF0,0x65,0x6A');
      return;
     }
   EntLoadZones();
   int z = EntZoneAt(clickPrice);
   if(z < 0)
     {
      if(typed)
         EntSay("Refus : " + DoubleToString(clickPrice, _Digits) + " n'est dans aucune zone verte", C'0xF0,0x65,0x6A');
      return;
     }
   MqlTick t;
   double a = AtrM15(_Symbol);
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0 || a <= 0)
     {
      EntSay("Refus : pas de prix ou d'ATR sur " + _Symbol, C'0xF0,0x65,0x6A');
      return;
     }
   int dg = _Digits;
   double px = (side > 0) ? t.ask : t.bid, entry = 0;
   bool market = false;
   if(typed)
     {
      // v1.33 : le prix tapé est respecté. Achat : limite sous le prix, ou au marché si le prix est déjà dans la zone.
      if(side * (px - clickPrice) > 0)
         entry = clickPrice;                                   // achat : prix au-dessus du niveau tapé -> limite
      else if(px >= ez_lo[z] && px <= ez_hi[z])
        {
         market = true;                                        // déjà dans la zone, au niveau tapé ou au-delà
         entry = px;
        }
      else
        {
         EntSay("Refus : le prix a déjà dépassé la zone " + ez_nm[z] + " (ce serait poursuivre)", C'0xF0,0x65,0x6A');
         return;
        }
     }
   else if(px >= ez_lo[z] && px <= ez_hi[z])
     {
      market = true;
      entry = px;
     }
   else if(side > 0 && px > ez_hi[z])
      entry = ez_hi[z];
   else if(side < 0 && px < ez_lo[z])
      entry = ez_lo[z];
   else
     {
      EntSay("Refus : la zone " + ez_nm[z] + " est DEVANT le prix (ce serait poursuivre)", C'0xF0,0x65,0x6A');
      return;
     }
   if(InpEntNoStretch)
     {
      FALSet fs;
      FAL_Get(_Symbol, fs);
      double adr = EntAdr20();
      if(fs.dayOk && adr > 0 && side * (entry - fs.Ouv) > adr)
        {
         EntSay("Refus : déjà plus de 1 ADR depuis l'ouverture (zone de prise de profit)", C'0xF0,0x65,0x6A');
         return;
        }
     }
   if(InpEntOnePerCcy)
     {
      string who;
      if(EntCcyBusy(who))
        {
         EntSay("Refus : une seule position par devise (" + who + ")", C'0xF0,0x65,0x6A');
         return;
        }
     }
   double sl = 0, tp = 0;
   string slz = "", tpz = "";
   if(side > 0)
     {
      for(int i = z - 1; i >= 0; i--)
         if(entry - ez_lo[i] >= 0.5 * a)
           { sl = ez_lo[i]; slz = ez_nm[i]; break; }
      for(int i = z + 1; i < ez_n; i++)
         if(ez_lo[i] - entry >= 0.3 * a)
           { tp = ez_lo[i]; tpz = ez_nm[i]; break; }
     }
   else
     {
      for(int i = z + 1; i < ez_n; i++)
         if(ez_hi[i] - entry >= 0.5 * a)
           { sl = ez_hi[i]; slz = ez_nm[i]; break; }
      for(int i = z - 1; i >= 0; i--)
         if(entry - ez_hi[i] >= 0.3 * a)
           { tp = ez_hi[i]; tpz = ez_nm[i]; break; }
     }
   if(sl == 0)
     {
      sl = (side > 0) ? ez_lo[z] - a : ez_hi[z] + a;
      slz = "1 ATR (pas de zone derrière)";
     }
   if(slIn > 0)                                            // v1.33 : SL tapé par toi
     {
      if(side * (entry - slIn) <= 0)
        {
         EntSay("Refus : SL du mauvais côté (" + (side > 0 ? "achat : SL sous l'entrée" : "vente : SL au-dessus de l'entrée") + ")", C'0xF0,0x65,0x6A');
         return;
        }
      sl = slIn;
      slz = "tapé";
     }
   if(tpIn > 0)                                            // v1.33 : TP tapé par toi
     {
      if(side * (tpIn - entry) <= 0)
        {
         EntSay("Refus : TP du mauvais côté (" + (side > 0 ? "achat : TP au-dessus de l'entrée" : "vente : TP sous l'entrée") + ")", C'0xF0,0x65,0x6A');
         return;
        }
      tp = tpIn;
      tpz = "tapé";
     }
   entry = NormalizeDouble(entry, dg);
   sl = NormalizeDouble(sl, dg);
   tp = (tp > 0) ? NormalizeDouble(tp, dg) : 0;
   double lot;
   string w;
   if(!EntCalcLot(side, entry, sl, lot, w))
     {
      EntSay("Refus : " + w, C'0xF0,0x65,0x6A');
      return;
     }
   ep_on = true;
   ep_side = side;
   ep_market = market;
   ep_kind = market ? 0 : 1;
   ep_entry = entry;
   ep_sl = sl;
   ep_tp = tp;
   ep_lot = lot;
   ep_zone = ez_nm[z];
   ep_slz = slz;
   ep_tpz = (tp > 0) ? tpz : "aucune zone devant (pas de TP)";
   ep_cas = cas;
   if(!InpEntConfirm)
      EntSend();
   else
      EntSay("Ordre prêt : vérifie puis CONFIRMER.", C'0xF0,0xC2,0x4B');
  }

// v1.33 · ACHAT / VENTE : l'entrée doit être dans une zone verte. Prix tapé dans « Entrée » (vide = prix actuel).
// v1.35 · MODE GESTION DU RISQUE : n'importe quelle paire, n'importe quel sens, n'importe quel prix.
// Le Gate ne juge plus la stratégie : il calcule le lot pour ton risque, pose SL et TP, et demande confirmation.
// Entrée vide = au marché. Prix tapé : limite s'il est « derrière » le prix, stop s'il est « devant ».
// SL vide = zone verte derrière l'entrée (au moins 0,5 ATR M15), sinon 1,5 ATR. TP vide = zone suivante, sinon aucun.
void EntRisk(const int side, const string casTxt = "risque")
  {
   ep_on = false;
   if(!g_trading)
     {
      EntSay("Gate en mode lecture : passe en TRADING ON.", C'0xF0,0xA7,0x42');
      return;
     }
   double typed = EditPrice("een"), slIn = EditPrice("esl"), tpIn = EditPrice("etp");
   MqlTick t;
   double a = AtrM15(_Symbol);
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0)
     {
      EntSay("Refus : pas de prix sur " + _Symbol, C'0xF0,0x65,0x6A');
      return;
     }
   int dg = _Digits;
   double px = (side > 0) ? t.ask : t.bid;
   double tol = MathMax(2.0 * (t.ask - t.bid), (a > 0 ? 0.05 * a : 0));
   double entry = px;
   int kind = 0;
   if(typed > 0 && MathAbs(typed - px) > tol)
     {
      entry = NormalizeDouble(typed, dg);
      kind = (side * (px - entry) > 0) ? 1 : 2;           // achat sous le prix = limite ; achat au-dessus = stop
     }
   if(a <= 0)
      a = MathAbs(t.ask - t.bid) * 10;
   EntLoadZones();
   int z = EntZoneAt(entry);
   double sl = 0, tp = 0;
   string slz = "", tpz = "";
   for(int i = 0; i < ez_n; i++)                            // zones triées du bas vers le haut
     {
      if(side > 0)
        {
         if(entry - ez_lo[i] >= 0.5 * a)
           { sl = ez_lo[i]; slz = ez_nm[i]; }               // la plus proche sous l'entrée
         if(tp == 0 && ez_lo[i] - entry >= 0.3 * a)
           { tp = ez_lo[i]; tpz = ez_nm[i]; }
        }
      else
        {
         if(sl == 0 && ez_hi[i] - entry >= 0.5 * a)
           { sl = ez_hi[i]; slz = ez_nm[i]; }               // la plus proche au-dessus de l'entrée
         if(entry - ez_hi[i] >= 0.3 * a)
           { tp = ez_hi[i]; tpz = ez_nm[i]; }
        }
     }
   if(sl == 0)
     {
      sl = entry - side * InpLimitStopAtr * a;
      slz = DoubleToString(InpLimitStopAtr, 1) + " ATR";
     }
   if(slIn > 0)
     {
      if(side * (entry - slIn) <= 0)
        {
         EntSay("Refus : SL du mauvais côté (" + (side > 0 ? "achat : SL sous l'entrée" : "vente : SL au-dessus de l'entrée") + ")", C'0xF0,0x65,0x6A');
         return;
        }
      sl = slIn;
      slz = "tapé";
     }
   if(tpIn > 0)
     {
      if(side * (tpIn - entry) <= 0)
        {
         EntSay("Refus : TP du mauvais côté (" + (side > 0 ? "achat : TP au-dessus de l'entrée" : "vente : TP sous l'entrée") + ")", C'0xF0,0x65,0x6A');
         return;
        }
      tp = tpIn;
      tpz = "tapé";
     }
   sl = NormalizeDouble(sl, dg);
   tp = (tp > 0) ? NormalizeDouble(tp, dg) : 0;
   double lot;
   string w;
   double used = 0;
   double allow = RiskAllowed(w, used);                     // v1.38 : risque par trade, sous le plafond total
   if(allow <= 0)
     {
      EntSay("Refus : " + w, C'0xF0,0x65,0x6A');
      return;
     }
   if(!EntCalcLot(side, entry, sl, lot, w, allow))
     {
      EntSay("Refus : " + w, C'0xF0,0x65,0x6A');
      return;
     }
   ep_on = true;
   ep_side = side;
   ep_kind = kind;
   ep_market = (kind == 0);
   ep_entry = entry;
   ep_sl = sl;
   ep_tp = tp;
   ep_lot = lot;
   ep_zone = (z >= 0) ? ez_nm[z] : "prix libre";
   ep_slz = slz;
   ep_tpz = (tp > 0) ? tpz : "pas de TP (aucune zone devant)";
   ep_cas = casTxt;
   ep_risk = RiskOfTrade(_Symbol, side > 0, lot, entry, sl);
   ep_used = used;
   double risk = ep_risk;
   string rr = (tp > 0) ? " · ratio 1:" + DoubleToString(MathAbs(tp - entry) / MathMax(MathAbs(entry - sl), _Point), 1) : "";
   string warn = "";
   string who;
   if(e_b >= 0 && e_q >= 0 && EntCcyBusy(who))
      warn = " · attention, déjà exposé : " + who;
   if(!InpEntConfirm)
      EntSend();
   else
      EntSay("Risque " + DoubleToString(risk, 0) + " " + AccountInfoString(ACCOUNT_CURRENCY) + rr + warn + " · CONFIRMER ?",
             warn != "" ? C'0xF0,0xA7,0x42' : C'0xF0,0xC2,0x4B');
  }

// v1.38 · MODE DUEL : une seule barrière, le duel (jour ou session) ; puis ordre au marché / en attente + risque plafonné
void EntDuel(const int side)
  {
   Compute();
   if(!g_trading)
     {
      EntSay("Gate en mode lecture : passe en TRADING ON.", C'0xF0,0xA7,0x42');
      EntDraw();
      return;
     }
   string cas, why;
   int s0;
   if(!EntPairCase(cas, s0, why))
     {
      EntSay("Refus : " + why, C'0xF0,0x65,0x6A');
      EntDraw();
      return;
     }
   if(s0 != side)
     {
      EntSay("Refus : sens contraire au duel (" + (s0 > 0 ? "ACHAT" : "VENTE") + " seulement)", C'0xF0,0x65,0x6A');
      EntDraw();
      return;
     }
   EntRisk(side, cas);
   EntDraw();
  }

void EntFromButton(const int side)
  {
   Compute();
   if(!g_trading)
     {
      EntSay("Gate en mode lecture : passe en TRADING ON.", C'0xF0,0xA7,0x42');
      EntDraw();
      return;
     }
   string cas, why;
   int s0;
   if(!EntPairCase(cas, s0, why))
     {
      EntSay("Refus : " + why, C'0xF0,0x65,0x6A');
      EntDraw();
      return;
     }
   if(s0 != side)
     {
      EntSay("Refus : sens contraire au duel (" + (s0 > 0 ? "ACHAT" : "VENTE") + " seulement)", C'0xF0,0x65,0x6A');
      EntDraw();
      return;
     }
   double typed = EditPrice("een"), sl = EditPrice("esl"), tp = EditPrice("etp");
   MqlTick t;
   if(!SymbolInfoTick(_Symbol, t) || t.bid <= 0)
     {
      EntSay("Refus : pas de prix sur " + _Symbol, C'0xF0,0x65,0x6A');
      EntDraw();
      return;
     }
   double p = (typed > 0) ? NormalizeDouble(typed, _Digits) : ((side > 0) ? t.ask : t.bid);
   EntLoadZones();
   if(EntZoneAt(p) < 0)
     {
      EntSay(typed > 0 ? "Refus : " + DoubleToString(p, _Digits) + " n'est dans aucune zone verte"
                       : "Refus : le prix n'est pas dans une zone verte. Tape le prix de la zone dans Entrée.", C'0xF0,0x65,0x6A');
      EntDraw();
      return;
     }
   EntPrepare(p, true, NormalizeDouble(sl, _Digits), NormalizeDouble(tp, _Digits));
   EntDraw();
  }

void EntLog(const string sens, const string kind, const string res)
  {
   int h = FileOpen("ForexAverage_Entree_journal.csv", FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI, ';');
   if(h == INVALID_HANDLE)
      return;
   if(FileSize(h) == 0)
      FileWrite(h, "heure_serveur", "paire", "sens", "type", "case", "zone", "entree", "stop", "zone_stop", "tp", "zone_tp", "lot", "resultat");
   FileSeek(h, 0, SEEK_END);
   FileWrite(h, TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES), _Symbol, sens, kind, ep_cas, ep_zone, DoubleToString(ep_entry, _Digits),
             DoubleToString(ep_sl, _Digits), ep_slz, DoubleToString(ep_tp, _Digits), ep_tpz, DoubleToString(ep_lot, 2), res);
   FileClose(h);
  }

void EntSend()
  {
   if(!ep_on)
      return;
   if(!g_trading)
     {
      EntSay("Gate en mode lecture : passe en TRADING ON pour envoyer.", C'0xF0,0xA7,0x42');
      return;
     }
   if(!(bool)TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !(bool)MQLInfoInteger(MQL_TRADE_ALLOWED))
     {
      EntSay("Refus : Algo Trading désactivé dans MetaTrader", C'0xF0,0x65,0x6A');
      return;
     }
   string cas, why;
   int side;
   if(!InpRiskMode && (!EntPairCase(cas, side, why) || side != ep_side))
     {
      ep_on = false;
      EntSay("Annulé : le duel a changé (" + (why != "" ? why : "sens différent") + ")", C'0xF0,0x65,0x6A');
      return;
     }
   string rw;
   double rused;
   double rallow = RiskAllowed(rw, rused);                  // v1.38 : le plafond est revérifié à l'envoi
   if(RiskOfTrade(_Symbol, ep_side > 0, ep_lot, ep_entry, ep_sl) > rallow + 0.005)
     {
      ep_on = false;
      EntSay("Annulé : risque dépassé" + (rw != "" ? " (" + rw + ")" : " (le compte a changé, relance)"), C'0xF0,0x65,0x6A');
      return;
     }
   string cmt = "FA " + ep_cas + " " + ep_zone;
   if(StringLen(cmt) > 30)
      cmt = StringSubstr(cmt, 0, 30);
   bool ok;
   if(ep_market)
      ok = (ep_side > 0) ? g_trade.Buy(ep_lot, _Symbol, 0.0, ep_sl, ep_tp, cmt) : g_trade.Sell(ep_lot, _Symbol, 0.0, ep_sl, ep_tp, cmt);
   else if(ep_kind == 2)                                    // v1.35 : ordre stop (entrée au-delà du prix actuel)
      ok = (ep_side > 0) ? g_trade.BuyStop(ep_lot, ep_entry, _Symbol, ep_sl, ep_tp, ORDER_TIME_GTC, 0, cmt)
                         : g_trade.SellStop(ep_lot, ep_entry, _Symbol, ep_sl, ep_tp, ORDER_TIME_GTC, 0, cmt);
   else
      ok = (ep_side > 0) ? g_trade.BuyLimit(ep_lot, ep_entry, _Symbol, ep_sl, ep_tp, ORDER_TIME_GTC, 0, cmt)
                         : g_trade.SellLimit(ep_lot, ep_entry, _Symbol, ep_sl, ep_tp, ORDER_TIME_GTC, 0, cmt);
   uint rc = g_trade.ResultRetcode();
   string kind = ep_market ? "au marché" : (ep_kind == 2 ? "stop" : "limite");
   string sens = (ep_side > 0) ? "ACHAT" : "VENTE";
   if(ok && (rc == TRADE_RETCODE_DONE || rc == TRADE_RETCODE_PLACED || rc == TRADE_RETCODE_DONE_PARTIAL))
     {
      if(!ep_market && InpEntLimitHours > 0)
         GlobalVariableSet(EPFX + "exp_" + IntegerToString((long)g_trade.ResultOrder()), (double)(TimeCurrent() + InpEntLimitHours * 3600));
      EntLog(sens, kind, "ENVOYÉ");
      ep_on = false;
      ObjectSetString(0, PFX + "een", OBJPROP_TEXT, "");     // v1.33 : cases vidées après l'envoi (pas de vieux prix réutilisé)
      ObjectSetString(0, PFX + "esl", OBJPROP_TEXT, "");
      ObjectSetString(0, PFX + "etp", OBJPROP_TEXT, "");
      EntSay(sens + " " + kind + " envoyé · " + DoubleToString(ep_lot, 2) + " lot · " + ep_zone, C'0x4C,0xC3,0x8A');
     }
   else
     {
      EntLog(sens, kind, "REJETÉ " + IntegerToString((int)rc));
      ep_on = false;
      EntSay("Rejeté (" + IntegerToString((int)rc) + ") " + g_trade.ResultRetcodeDescription(), C'0xF0,0x65,0x6A');
     }
  }

void EntExpire()
  {
   if(InpEntLimitHours <= 0)
      return;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
     {
      ulong tk = OrderGetTicket(i);
      if(tk == 0 || OrderGetInteger(ORDER_MAGIC) != InpMagic)
         continue;
      string k = EPFX + "exp_" + IntegerToString((long)tk);
      if(GlobalVariableCheck(k) && TimeCurrent() >= (datetime)(long)GlobalVariableGet(k) && g_trade.OrderDelete(tk))
        {
         GlobalVariableDel(k);
         EntSay("Ordre limite annulé après " + IntegerToString(InpEntLimitHours) + " h sans exécution.", C'0xA7,0xAD,0xB7');
        }
     }
  }

//--- petit panneau (coin bas gauche)
void EntLbl(const string id, const int x, const int y, string t, const color c, const string f, const int sz)
  {
   string n = EPFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_LOWER);
      ObjectSetInteger(0, n, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   if(t == "")
      t = " ";
   if(StringLen(t) > 62)
      t = StringSubstr(t, 0, 61) + "…";
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, t);
   ObjectSetString(0, n, OBJPROP_FONT, f);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, sz);
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void EntBtn(const string id, const int x, const int y, const int w, const int h, const string t, const color bg)
  {
   string n = EPFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_LOWER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   ObjectSetString(0, n, OBJPROP_TEXT, t);
   ObjectSetString(0, n, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, C'0xE6,0xE8,0xEB');
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, C'0x2C,0x32,0x3C');
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }

int EntPanelH() { return ep_on ? 166 : 66; }      // v1.38 : une ligne de plus (calculatrice de risque)

void EntDraw()
  {
   if(!InpEntOn)
      return;
   // v1.34 : la boîte du bas ne s'affiche que pendant la préparation d'un ordre ou 20 s après un message
   // (avant, elle restait en permanence par-dessus le panneau de l'Analyste)
   if(!ep_on && (e_msg == "" || TimeLocal() - e_msgT > 20))
     {
      if(ObjectFind(0, EPFX + "bg") >= 0)
        {
         ObjectsDeleteAll(0, EPFX);
         ChartRedraw(0);
        }
      return;
     }
   int W = 460, x = InpEntX, y0 = InpEntY, h = EntPanelH();
   string n = EPFX + "bg";
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_LOWER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C'0x1A,0x1E,0x25');
      ObjectSetInteger(0, n, OBJPROP_COLOR, C'0x2C,0x32,0x3C');
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y0 + h);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, W);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   string cas, why;
   int side;
   bool ok = EntPairCase(cas, side, why);
   int y = y0 + h - 8;
   EntLbl("t1", x + 10, y, (InpRiskMode ? "ORDRE · GESTION DU RISQUE · " : (InpDuelMode ? "ORDRE · DUEL + RISQUE · " : "ENTRÉE PAR ZONE VERTE · ")) + _Symbol + (g_trading ? " · TRADING ON" : " · mode lecture"),
          C'0xF0,0xC2,0x4B', "Segoe UI Semibold", 9);
   y -= 20;
   if(InpRiskMode)                                   // v1.35 : aucune règle de stratégie, juste le risque
      EntLbl("t2", x + 10, y, "Lot calculé pour " + DoubleToString(InpRiskPercent, 2) + " % de risque · aucune sortie automatique",
             C'0xA7,0xAD,0xB7', "Segoe UI", 8);
   else
      EntLbl("t2", x + 10, y, ok ? cas + " · " + (side > 0 ? "ACHAT" : "VENTE") + " seulement · duel tenu (Devises)" : why,
             ok ? C'0x4C,0xC3,0x8A' : C'0xF0,0x65,0x6A', "Segoe UI", 8);
   y -= 18;
   EntLbl("t3", x + 10, y, e_msg, e_msgC, "Segoe UI", 8);
   y -= 18;
   if(ep_on)
     {
      int dg = _Digits;
      EntLbl("p1", x + 10, y, (ep_side > 0 ? "ACHAT " : "VENTE ") + (ep_market ? "au marché " : (ep_kind == 2 ? "STOP " : "LIMITE ")) + DoubleToString(ep_entry, dg) + " · zone " + ep_zone,
             C'0xE6,0xE8,0xEB', "Segoe UI Semibold", 8);
      y -= 16;
      EntLbl("p2", x + 10, y, "Stop " + DoubleToString(ep_sl, dg) + " · " + ep_slz, C'0xF0,0x65,0x6A', "Segoe UI", 8);
      y -= 16;
      EntLbl("p3", x + 10, y, "TP " + (ep_tp > 0 ? DoubleToString(ep_tp, dg) + " · " + ep_tpz : ep_tpz), C'0x4C,0xC3,0x8A', "Segoe UI", 8);
      y -= 16;
      double bal = MathMax(AccountInfoDouble(ACCOUNT_BALANCE), 1);
      double pips = MathAbs(ep_entry - ep_sl) / MathMax(PipSz(_Symbol), _Point);
      EntLbl("p4", x + 10, y, "Lot " + DoubleToString(ep_lot, 2) + " · risque " + DoubleToString(ep_risk, 2) + " " + AccountInfoString(ACCOUNT_CURRENCY) +
             " (" + DoubleToString(ep_risk / bal * 100.0, 2) + " %) · stop " + DoubleToString(pips, 1) + " pips",
             C'0xE6,0xE8,0xEB', "Segoe UI Semibold", 8);
      y -= 16;
      string capTxt = (InpMaxTotalRisk > 0) ? "Total engagé après : " + DoubleToString((ep_used + ep_risk) / bal * 100.0, 2) + " % sur " + DoubleToString(InpMaxTotalRisk, 2) + " % max"
                                             : "Pas de plafond total";
      EntLbl("p5", x + 10, y, capTxt + " · jamais de sortie auto", C'0xA7,0xAD,0xB7', "Segoe UI", 8);
      EntBtn("ok", x + 10, y0 + 28, 140, 22, "CONFIRMER", C'0x1F,0x5C,0x3E');
      EntBtn("no", x + 160, y0 + 28, 100, 22, "ANNULER", C'0x26,0x2B,0x34');
     }
   else
     {
      ObjectDelete(0, EPFX + "p1");
      ObjectDelete(0, EPFX + "p2");
      ObjectDelete(0, EPFX + "p3");
      ObjectDelete(0, EPFX + "p4");
      ObjectDelete(0, EPFX + "p5");
      ObjectDelete(0, EPFX + "ok");
      ObjectDelete(0, EPFX + "no");
     }
   ChartRedraw(0);
  }

bool EntInPanel(const int mx, const int my)
  {
   int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);
   int top = ch - (InpEntY + EntPanelH()), bot = ch - InpEntY;
   if(mx >= InpEntX && mx <= InpEntX + 460 && my >= top && my <= bot)
      return true;
   // clic sur le panneau du Gate : jamais un ordre
   if(mx >= g_px && mx <= g_px + S(g_TW) && my >= g_py && my <= g_py + S(g_H))
      return true;
   return false;
  }

void EntInit()
  {
   e_b = -1;
   e_q = -1;
   for(int p = 0; p < 28; p++)
      if(StringFind(_Symbol, E_PN[p]) >= 0)
        {
         for(int c = 0; c < 8; c++)
           {
            if(E_CCY[c] == StringSubstr(E_PN[p], 0, 3))
               e_b = c;
            if(E_CCY[c] == StringSubstr(E_PN[p], 3, 3))
               e_q = c;
           }
         break;
        }
   ep_on = false;
   EntDraw();
  }

void EntDeinit() { ObjectsDeleteAll(0, EPFX); }

void EntTimer()
  {
   if(!InpEntOn)
      return;
   EntExpire();
   EntDraw();
  }

// renvoie true si l'événement a été traité par le module
bool EntEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(!InpEntOn)
      return false;
   if(id == CHARTEVENT_OBJECT_CLICK && StringFind(sparam, EPFX) == 0)
     {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      string o = StringSubstr(sparam, StringLen(EPFX));
      if(o == "ok")
         EntSend();
      else if(o == "no")
        {
         ep_on = false;
         EntSay("Ordre annulé.", C'0xA7,0xAD,0xB7');
        }
      EntDraw();
      return true;
     }
   if(id == CHARTEVENT_CLICK)
     {
      if(g_drag || !InpEntChartClick)
         return false;
      int mx = (int)lparam, my = (int)dparam;
      if(EntInPanel(mx, my))
         return false;
      int sub = 0;
      datetime t;
      double price;
      if(!ChartXYToTimePrice(0, mx, my, sub, t, price) || sub != 0)
         return false;
      EntLoadZones();
      if(EntZoneAt(price) < 0)
         return false;                  // clic hors zone verte : rien
      EntPrepare(price);
      EntDraw();
      return true;
     }
   return false;
  }

//==================================================================
//  v1.36 · REVUE DU TRADE + STOP GELÉ
//  Après l'ouverture, le Gate passe le trade en revue avec Bil :
//  quelle case, quelle émotion, puis trois boutons toujours visibles.
//  « C'EST UNE ERREUR » coupe tout, tout de suite, sans « es-tu sûr ».
//  « JE DOUTE » coupe la moitié et rapproche le stop.
//  Le Gate ne sort jamais de lui-même : il exécute la décision de Bil.
//  Stop gelé : un stop ne peut que se rapprocher, jamais s'éloigner.
//==================================================================
#define RPFX "FAGR_"
void RDraw();

string R_CASES[5] = {"1×1", "1×2", "2×1", "Impulsion", "Hors plan"};
string R_EMOS[5]  = {"Calme", "Pressé", "Peur de rater", "Revanche", "Ennui"};

string r_sym[];      // une « idée » = un symbole + un sens (plusieurs positions possibles)
int    r_side[];
int    r_n = 0;
int    r_cur = 0;    // idée affichée
string r_msg = "";
color  r_msgC = clrSilver;
datetime r_msgT = 0;

datetime r_taArm = 0;                              // v1.38 : TOUT COUPER armé (deux clics)
string RKey(const string sym, const int side) { return RPFX + sym + (side > 0 ? "+" : "-") + "_"; }
double RGet(const string k, const double d = 0) { return GlobalVariableCheck(k) ? GlobalVariableGet(k) : d; }
void   RSet(const string k, const double v) { GlobalVariableSet(k, v); }

void RSay(const string m, const color c)
  {
   r_msg = m;
   r_msgC = c;
   r_msgT = TimeLocal();
   Print("Revue : ", m);
  }

// liste des idées ouvertes (toutes paires, tous comptes de ce terminal)
void RCollect()
  {
   r_n = 0;
   ArrayResize(r_sym, 0);
   ArrayResize(r_side, 0);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      string s = PositionGetString(POSITION_SYMBOL);
      int sd = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      bool seen = false;
      for(int k = 0; k < r_n; k++)
         if(r_sym[k] == s && r_side[k] == sd)
            seen = true;
      if(seen)
         continue;
      ArrayResize(r_sym, r_n + 1);
      ArrayResize(r_side, r_n + 1);
      r_sym[r_n] = s;
      r_side[r_n] = sd;
      r_n++;
     }
  }

// résumé d'une idée : nombre de positions, lots, prix moyen, résultat
void RSum(const string sym, const int side, int &npos, double &lots, double &avg, double &pl)
  {
   npos = 0;
   lots = 0;
   avg = 0;
   pl = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetString(POSITION_SYMBOL) != sym)
         continue;
      int sd = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      if(sd != side)
         continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      npos++;
      lots += v;
      avg += v * PositionGetDouble(POSITION_PRICE_OPEN);
      pl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
     }
   if(lots > 0)
      avg /= lots;
  }

// journal des revues (MQL5/Files/FA_Revue.csv)
void RLog(const string sym, const int side, const string evt)
  {
   if(!InpRevLog)
      return;
   int np;
   double lots, avg, pl;
   RSum(sym, side, np, lots, avg, pl);
   string k = RKey(sym, side);
   int c = (int)RGet(k + "case", -1), e = (int)RGet(k + "emo", -1);
   int h = FileOpen("FA_Revue.csv", FILE_READ | FILE_WRITE | FILE_TXT | FILE_ANSI | FILE_SHARE_READ);
   if(h == INVALID_HANDLE)
      return;
   if(FileSize(h) == 0)
      FileWriteString(h, "heure;compte;paire;sens;positions;lots;prix_moyen;resultat;case;emotion;evenement\r\n");
   FileSeek(h, 0, SEEK_END);
   FileWriteString(h, TimeToString(TimeLocal(), TIME_DATE | TIME_MINUTES) + ";" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + ";"
                   + sym + ";" + (side > 0 ? "achat" : "vente") + ";" + IntegerToString(np) + ";" + DoubleToString(lots, 2) + ";"
                   + DoubleToString(avg, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) + ";" + DoubleToString(pl, 2) + ";"
                   + (c >= 0 ? R_CASES[c] : "") + ";" + (e >= 0 ? R_EMOS[e] : "") + ";" + evt + "\r\n");
   FileClose(h);
  }

// ---------- STOP GELÉ ----------
void RFreeze()
  {
   if(!InpFreezeSL)
      return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0)
         continue;
      string s = PositionGetString(POSITION_SYMBOL);
      bool buy = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY);
      double sl = PositionGetDouble(POSITION_SL), tp = PositionGetDouble(POSITION_TP);
      double pt = SymbolInfoDouble(s, SYMBOL_POINT);
      string k = RPFX + "sl_" + IntegerToString((long)tk);
      if(!GlobalVariableCheck(k))
        {
         GlobalVariableSet(k, sl);                       // premier passage : on retient le stop tel qu'il est
         continue;
        }
      double rec = GlobalVariableGet(k);
      if(rec <= 0)
        {
         if(sl > 0)
            GlobalVariableSet(k, sl);
         continue;
        }
      bool worse = (sl == 0) || (buy ? sl < rec - pt / 2 : sl > rec + pt / 2);
      bool tighter = (sl > 0) && (buy ? sl > rec + pt / 2 : sl < rec - pt / 2);
      if(tighter)
         GlobalVariableSet(k, sl);
      else if(worse)
        {
         if(g_trade.PositionModify(tk, rec, tp))
            RSay("Stop gelé : " + s + " remis à " + DoubleToString(rec, (int)SymbolInfoInteger(s, SYMBOL_DIGITS)) + ". Un stop ne recule pas.", C'0xF0,0xA7,0x42');
        }
     }
   // ménage : les stops retenus de positions fermées
   for(int g = GlobalVariablesTotal() - 1; g >= 0; g--)
     {
      string n = GlobalVariableName(g);
      if(StringFind(n, RPFX + "sl_") != 0)
         continue;
      ulong tk = (ulong)StringToInteger(StringSubstr(n, StringLen(RPFX + "sl_")));
      if(!PositionSelectByTicket(tk))
         GlobalVariableDel(n);
     }
  }

// ---------- LES ACTIONS ----------
int RCloseAll(const string sym, const int side)
  {
   int nf, no;                                     // v1.38 : TOUTES les positions et ordres de la paire, fermeture vérifiée
   int nc = CloseEverything(sym, nf, no);
   if(nf > 0)
      RSay("ATTENTION : " + IntegerToString(nf) + " position(s) " + sym + " pas fermée(s). Coupe à la main !", C'0xF0,0x65,0x6A');
   return nc;
  }

void RHalf(const string sym, const int side)
  {
   double step = SymbolInfoDouble(sym, SYMBOL_VOLUME_STEP), vmin = SymbolInfoDouble(sym, SYMBOL_VOLUME_MIN);
   ulong tks[];
   int nt = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetString(POSITION_SYMBOL) != sym)
         continue;
      int sd = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      if(sd != side)
         continue;
      ArrayResize(tks, nt + 1);
      tks[nt++] = tk;
     }
   if(nt >= 2)                                   // plusieurs positions : on en ferme la moitié
     {
      for(int i = 0; i < (nt + 1) / 2; i++)
         CloseTicketSure(tks[i]);
     }
   else if(nt == 1 && PositionSelectByTicket(tks[0]))
     {
      double v = PositionGetDouble(POSITION_VOLUME);
      double half = MathFloor(v / 2.0 / step) * step;
      if(half >= vmin)
        {
         g_trade.SetTypeFillingBySymbol(sym);              // v1.38 : remplissage du bon symbole
         g_trade.PositionClosePartial(tks[0], half);
         g_trade.SetTypeFillingBySymbol(_Symbol);
        }
     }
   // stop rapproché sur le reste : sous l'ouverture du jour si elle protège, sinon 1 ATR M15
   double a = AtrM15(sym), open = iOpen(sym, PERIOD_D1, 0);
   MqlTick t;
   if(a <= 0 || !SymbolInfoTick(sym, t))
      return;
   double px = (side > 0) ? t.bid : t.ask;
   double cand = (side * (px - open) > 0.3 * a) ? open - side * 0.1 * a : px - side * 1.0 * a;
   double minD = (SymbolInfoInteger(sym, SYMBOL_TRADE_STOPS_LEVEL) + 2) * SymbolInfoDouble(sym, SYMBOL_POINT);
   if(side * (px - cand) < minD)
      return;
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   cand = NormalizeDouble(cand, dg);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || PositionGetString(POSITION_SYMBOL) != sym)
         continue;
      int sd = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? 1 : -1;
      if(sd != side)
         continue;
      double sl = PositionGetDouble(POSITION_SL);
      if(sl == 0 || side * (cand - sl) > 0)               // seulement s'il est plus serré
         g_trade.PositionModify(tk, cand, PositionGetDouble(POSITION_TP));
     }
  }

// ---------- LES RAPPELS ----------
// faut-il reposer la question « toujours d'accord ? »
void RCheckAsk(const string sym, const int side)
  {
   string k = RKey(sym, side);
   if(!GlobalVariableCheck(k + "t0"))
     {
      RSet(k + "t0", (double)TimeLocal());
      RSet(k + "next", (double)TimeLocal() + 60 * InpRevFirstMin);
      RSet(k + "ask", 0);
      RSet(k + "trig", 0);
      RLog(sym, side, "ouverture vue");
     }
   if(RGet(k + "ask") > 0.5)
      return;
   string why = "";
   double nx = RGet(k + "next");
   if(nx > 0 && TimeLocal() >= (datetime)nx)
     {
      why = "Point d'étape";
      RSet(k + "next", 0);
     }
   // la lecture se retourne contre le trade (Devises, Analyste)
   if(StringLen(sym) >= 6)
     {
      string b = StringSubstr(sym, 0, 3), q = StringSubstr(sym, 3, 3);
      string st = (side > 0) ? b : q, wk = (side > 0) ? q : b;
      int trig = (int)RGet(k + "trig");
      if(FadFresh() && GlobalVariableCheck("FAD_" + st + "_wins"))
        {
         if((trig & 1) == 0 && (FadGet(st, "wins") <= 4 || FadGet(wk, "wins") >= 3))
           {
            why = "Le duel a cassé (" + st + " " + IntegerToString((int)FadGet(st, "wins")) + "/7, " + wk + " " + IntegerToString((int)FadGet(wk, "wins")) + "/7)";
            trig |= 1;
           }
        }
      string ka = "FAA_sv_" + st + "_read", kb = "FAA_sv_" + wk + "_read";
      if((trig & 2) == 0 && ((GlobalVariableCheck(ka) && GlobalVariableGet(ka) == 3) || (GlobalVariableCheck(kb) && GlobalVariableGet(kb) == 3)))
        {
         why = "L'Analyste voit un retournement sur le " + ((GlobalVariableCheck(ka) && GlobalVariableGet(ka) == 3) ? st : wk);
         trig |= 2;
        }
      RSet(k + "trig", trig);
     }
   if(why != "")
     {
      RSet(k + "ask", 1);
      RSay(sym + " : " + why + ". Toujours d'accord avec ce trade ?", C'0xF0,0xA7,0x42');
      if(InpRevSound)
         PlaySound("alert2.wav");
      if(InpRevPush)
         SendNotification("Revue " + sym + " : " + why + ". Toujours d'accord ?");
     }
  }

// ménage : idées fermées
void RForget()
  {
   for(int g = GlobalVariablesTotal() - 1; g >= 0; g--)
     {
      string n = GlobalVariableName(g);
      if(StringFind(n, RPFX) != 0 || StringFind(n, RPFX + "sl_") == 0)
         continue;
      string rest = StringSubstr(n, StringLen(RPFX));
      int p = StringFind(rest, "+_");
      int sd = 1;
      if(p < 0)
        {
         p = StringFind(rest, "-_");
         sd = -1;
        }
      if(p < 0)
         continue;
      string sym = StringSubstr(rest, 0, p);
      bool open = false;
      for(int k = 0; k < r_n; k++)
         if(r_sym[k] == sym && r_side[k] == sd)
            open = true;
      if(!open)
        {
         if(StringFind(n, "_t0") > 0)
            RLog(sym, sd, "fermée");
         GlobalVariableDel(n);
        }
     }
  }

void RevTimer()
  {
   if(!InpRevOn)
      return;
   RFreeze();
   RCollect();
   RForget();
   for(int k = 0; k < r_n; k++)
      RCheckAsk(r_sym[k], r_side[k]);
   // l'idée affichée : d'abord celle qui pose une question, sinon celle du graphique, sinon la plus récente
   int pick = -1;
   for(int k = 0; k < r_n && pick < 0; k++)
     {
      string kk = RKey(r_sym[k], r_side[k]);
      if(RGet(kk + "ask") > 0.5 || RGet(kk + "case", -1) < 0 || RGet(kk + "emo", -1) < 0)
         pick = k;
     }
   if(pick < 0 && r_cur >= 0 && r_cur < r_n)
      pick = r_cur;
   if(pick < 0)
      for(int k = 0; k < r_n; k++)
         if(r_sym[k] == _Symbol)
            pick = k;
   if(pick < 0 && r_n > 0)
      pick = 0;
   r_cur = pick;
   RDraw();
  }

// ---------- LE PANNEAU ----------
void RBox(const string id, const int x, const int y, const int w, const int h, const color bg, const color bd)
  {
   string n = RPFX + id;
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, n, OBJPROP_COLOR, bd);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_ZORDER, 20);
  }

void RLbl(const string id, const int x, const int y, const string t, const color c, const int sz = 8, const string f = "Segoe UI")
  {
   string n = RPFX + id;
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, StringSubstr(t, 0, 63));
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, sz);
   ObjectSetString(0, n, OBJPROP_FONT, f);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_ZORDER, 21);
  }

void RBtn(const string id, const int x, const int y, const int w, const int h, const string t, const color bg, const color fg)
  {
   string n = RPFX + id;
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, n, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, n, OBJPROP_YSIZE, h);
   ObjectSetString(0, n, OBJPROP_TEXT, t);
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, fg);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, 8);
   ObjectSetString(0, n, OBJPROP_FONT, "Segoe UI Semibold");
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_ZORDER, 22);
  }

void RDraw()
  {
   if(r_cur < 0 || r_cur >= r_n)
     {
      if(ObjectFind(0, RPFX + "bg") >= 0)
        {
         ObjectsDeleteAll(0, RPFX);
         ChartRedraw(0);
        }
      return;
     }
   string sym = r_sym[r_cur];
   int side = r_side[r_cur];
   string k = RKey(sym, side);
   int c = (int)RGet(k + "case", -1), e = (int)RGet(k + "emo", -1);
   bool ask = RGet(k + "ask") > 0.5;
   int np;
   double lots, avg, pl;
   RSum(sym, side, np, lots, avg, pl);
   int W = 380, H = 158;                             // v1.38 : rangée TOUT COUPER
   // on ne redessine tout que si quelque chose a changé (sinon le panneau clignote)
   static string lastSig = "";
   bool msgOn = (r_msg != "" && TimeLocal() - r_msgT < 120);
   string sig = sym + IntegerToString(side) + IntegerToString(c) + IntegerToString(e) + (ask ? "a" : "") + IntegerToString(np) + IntegerToString(r_n)
                + (msgOn ? r_msg : "") + (TimeLocal() - r_taArm <= 10 ? "T" : "") + IntegerToString(ChartGetInteger(0, CHART_WIDTH_IN_PIXELS)) + IntegerToString(ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS));
   if(sig == lastSig && ObjectFind(0, RPFX + "pl") >= 0)
     {
      ObjectSetString(0, RPFX + "pl", OBJPROP_TEXT, (pl >= 0 ? "+" : "") + DoubleToString(pl, 2));
      ObjectSetInteger(0, RPFX + "pl", OBJPROP_COLOR, pl >= 0 ? C'0x4C,0xC3,0x8A' : C'0xF0,0x65,0x6A');
      ChartRedraw(0);
      return;
     }
   lastSig = sig;
   ObjectsDeleteAll(0, RPFX);
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS), chh = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   int x = MathMax(4, cw - W - 70 + InpRevX), y = MathMax(4, chh - H - 30 + InpRevY);
   color bd = ask ? C'0xF0,0xA7,0x42' : C'0x3A,0x40,0x4A';
   RBox("bg", x, y, W, H, C'0x16,0x1A,0x20', bd);
   string head = "REVUE · " + sym + " " + (side > 0 ? "ACHAT" : "VENTE") + " · " + IntegerToString(np) + " pos · " + DoubleToString(lots, 2) + " lot";
   RLbl("t1", x + 10, y + 7, head, C'0xE0,0xB8,0x4A', 9, "Segoe UI Semibold");
   RLbl("pl", x + W - 90, y + 7, (pl >= 0 ? "+" : "") + DoubleToString(pl, 2), pl >= 0 ? C'0x4C,0xC3,0x8A' : C'0xF0,0x65,0x6A', 9, "Segoe UI Semibold");
   if(r_n > 1)
      RBtn("nx", x + W - 30, y + 4, 22, 18, ">", C'0x2A,0x30,0x38', clrWhite);
   int yy = y + 30;
   if(c < 0)
     {
      RLbl("q", x + 10, yy, "Quelle case ?", clrWhite, 9);
      yy += 20;
      int bw = (W - 20 - 4 * 4) / 5;
      for(int i = 0; i < 5; i++)
         RBtn("c" + IntegerToString(i), x + 10 + i * (bw + 4), yy, bw, 24, R_CASES[i], i == 4 ? C'0x6A,0x2A,0x2E' : C'0x2A,0x3A,0x4A', clrWhite);
     }
   else if(e < 0)
     {
      RLbl("q", x + 10, yy, "Comment je me sens ?", clrWhite, 9);
      yy += 20;
      int bw = (W - 20 - 4 * 4) / 5;
      for(int i = 0; i < 5; i++)
         RBtn("e" + IntegerToString(i), x + 10 + i * (bw + 4), yy, bw, 24, R_EMOS[i], (i == 2 || i == 3) ? C'0x6A,0x2A,0x2E' : C'0x2A,0x3A,0x4A', clrWhite);
     }
   else
     {
      string q = ask ? "Toujours d'accord avec ce trade ?" : R_CASES[c] + " · " + R_EMOS[e];
      RLbl("q", x + 10, yy, q, ask ? C'0xF0,0xA7,0x42' : C'0xA7,0xAD,0xB7', 9);
      yy += 20;
      int bw = (W - 20 - 8) / 3;
      RBtn("ok", x + 10, yy, bw, 26, "JE SUIS LE PLAN", C'0x1F,0x6B,0x45', clrWhite);
      RBtn("dt", x + 10 + bw + 4, yy, bw, 26, "JE DOUTE", C'0xB0,0x6A,0x1A', clrWhite);
      RBtn("er", x + 10 + 2 * (bw + 4), yy, bw, 26, "C'EST UNE ERREUR", C'0xB0,0x2A,0x2E', clrWhite);
     }
   yy += 34;
   string m = (r_msg != "" && TimeLocal() - r_msgT < 120) ? r_msg : "Erreur = je coupe tout · Doute = je coupe la moitié";
   RLbl("m1", x + 10, yy, StringSubstr(m, 0, 63), r_msg != "" && TimeLocal() - r_msgT < 120 ? r_msgC : C'0x6E,0x76,0x81', 8);
   if(StringLen(m) > 63)
      RLbl("m2", x + 10, yy + 15, StringSubstr(m, 63, 63), r_msgC, 8);
   // v1.38 : toujours visible, même avant les questions
   bool armed = (TimeLocal() - r_taArm <= 10);
   RBtn("ta", x + 10, y + H - 30, W - 20, 24, armed ? "CONFIRMER : TOUT COUPER (tout le compte)" : "TOUT COUPER (toutes les paires + ordres)",
        armed ? C'0xD0,0x30,0x30' : C'0x6A,0x2A,0x2E', clrWhite);
   ChartRedraw(0);
  }

bool RevEvent(const int id, const string sparam)
  {
   if(id != CHARTEVENT_OBJECT_CLICK || StringFind(sparam, RPFX) != 0)
      return false;
   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   if(r_cur < 0 || r_cur >= r_n)
      return true;
   string sym = r_sym[r_cur];
   int side = r_side[r_cur];
   string k = RKey(sym, side);
   string b = StringSubstr(sparam, StringLen(RPFX));
   if(b == "ta")                                    // v1.38 : TOUT COUPER (tout le compte), deux clics
     {
      if(TimeLocal() - r_taArm > 10)
        {
         r_taArm = TimeLocal();
         RSay("Reclique sur TOUT COUPER dans les 10 s pour tout fermer.", C'0xF0,0xA7,0x42');
        }
      else
        {
         r_taArm = 0;
         int nf, no;
         int nc = CloseEverything("", nf, no);
         RLog(sym, side, "tout couper");
         if(nf > 0)
            RSay("ATTENTION : " + IntegerToString(nf) + " position(s) pas fermée(s). Coupe à la main !", C'0xF0,0x65,0x6A');
         else
            RSay("Tout coupé : " + IntegerToString(nc) + " position(s), " + IntegerToString(no) + " ordre(s) supprimé(s).", C'0x4C,0xC3,0x8A');
         if(InpRevPush)
            SendNotification("Gate : tout coupé (" + IntegerToString(nc) + " positions, " + IntegerToString(no) + " ordres).");
        }
      RevTimer();
      return true;
     }
   if(b == "nx")
      r_cur = (r_cur + 1) % MathMax(r_n, 1);
   else if(StringLen(b) == 2 && StringSubstr(b, 0, 1) == "c")
     {
      int i = (int)StringToInteger(StringSubstr(b, 1));
      RSet(k + "case", i);
      if(i == 4)                                     // hors plan : la question revient vite
         RSet(k + "next", (double)TimeLocal() + 60 * InpRevRiskMin);
      RLog(sym, side, "case " + R_CASES[i]);
     }
   else if(StringLen(b) == 2 && StringSubstr(b, 0, 1) == "e")
     {
      int i = (int)StringToInteger(StringSubstr(b, 1));
      RSet(k + "emo", i);
      if(i == 2 || i == 3)                           // peur de rater, revanche : la question revient vite
         RSet(k + "next", (double)TimeLocal() + 60 * InpRevRiskMin);
      RLog(sym, side, "emotion " + R_EMOS[i]);
     }
   else if(b == "ok")
     {
      RSet(k + "ask", 0);
      RLog(sym, side, "je suis le plan");
      RSay("Noté : tu suis le plan sur " + sym + ".", C'0x4C,0xC3,0x8A');
     }
   else if(b == "dt")
     {
      int np;
      double lots, avg, pl;
      RSum(sym, side, np, lots, avg, pl);
      RLog(sym, side, "je doute");
      RHalf(sym, side);
      RSet(k + "ask", 0);
      RSay("Doute : moitié coupée sur " + sym + ", stop rapproché sur le reste.", C'0xF0,0xA7,0x42');
     }
   else if(b == "er")
     {
      int np;
      double lots, avg, pl;
      RSum(sym, side, np, lots, avg, pl);
      RLog(sym, side, "c'est une erreur");
      int n = RCloseAll(sym, side);
      bool left = false;
      for(int i = PositionsTotal() - 1; i >= 0 && !left; i--)
         if(PositionGetTicket(i) > 0 && PositionGetString(POSITION_SYMBOL) == sym)
            left = true;
      if(!left)
         RSay("Coupé : " + IntegerToString(n) + " position(s) sur " + sym + " (" + DoubleToString(pl, 2) + "). Bonne décision.", C'0x4C,0xC3,0x8A');
      if(InpRevPush)
         SendNotification("Revue : " + sym + " coupé (" + DoubleToString(pl, 2) + "). Bonne décision.");
     }
   RevTimer();
   return true;
  }

int OnInit()
  {
   G_UP    = ShortToString(0x25B2);
   G_DN    = ShortToString(0x25BC);
   G_SQ    = ShortToString(0x25A0);
   G_ARROW = ShortToString(0x2192);
   G_X     = ShortToString(0x00D7);
   G_DOT   = ShortToString(0x00B7);
   if(InpSafeSymbols)
     {
      // symboles présents dans toutes les polices (Windows, Wine, Mac)
      G_OK    = "OK";
      G_KO    = "X";
      G_RESET = "R";
      G_GRIP  = ShortToString(0x2261);
      G_WARN  = "!";
      G_READ  = ShortToString(0x2022);
     }
   else
     {
      G_OK    = ShortToString(0x2713);
      G_KO    = ShortToString(0x2717);
      G_RESET = ShortToString(0x27F2);
      G_GRIP  = ShortToString(0x283F);
      G_WARN  = ShortToString(0x26A0);
      G_READ  = ShortToString(0x25C9);
     }

   if(InpRefHour < 0 || InpRefHour > 23)
     {
      Print("InpRefHour doit être entre 0 et 23.");
      return INIT_PARAMETERS_INCORRECT;
     }
   if(InpRiskPercent <= 0 || InpRiskPercent > 10)
     {
      Print("InpRiskPercent doit être entre 0 et 10 %.");
      return INIT_PARAMETERS_INCORRECT;
     }
   int scale = (int)MathMax(80, MathMin(150, InpPanelScale));
   g_k = scale / 100.0 * (double)TerminalInfoInteger(TERMINAL_SCREEN_DPI) / 96.0;

   ArrayInitialize(g_wins, 0);
   ArrayInitialize(g_avg, 0);
   ArrayInitialize(g_prevRank, 0);
   ArrayInitialize(g_arrow, 0);
   for(int i = 0; i < 8; i++)
     {
      g_order[i] = i;
      g_arrowUntil[i] = 0;
      g_flashUntil[i] = 0;
     }
   g_objN = 0;
   g_refTime = 0;
   g_sel = -1;
   g_havePrev = false;
   g_drag = false;
   g_prevLeft = false;

   BuildPairs();

   g_trade.SetExpertMagicNumber((ulong)InpMagic);
   g_trade.SetDeviationInPoints((ulong)InpDeviationPoints);
   g_trade.SetTypeFillingBySymbol(_Symbol);

   // État conservé lors d'un simple changement de timeframe
   g_trading = InpAllowTrading;
   string tmp = "FAG_tmp_" + IntegerToString(ChartID()) + "_" + _Symbol;
   double slKeep = 0, tpKeep = 0;
   if(GlobalVariableCheck(tmp + "_trd"))
     {
      g_trading = (GlobalVariableGet(tmp + "_trd") > 0.5);
      slKeep = GlobalVariableGet(tmp + "_sl");
      tpKeep = GlobalVariableGet(tmp + "_tp");
      GlobalVariableDel(tmp + "_trd");
      GlobalVariableDel(tmp + "_sl");
      GlobalVariableDel(tmp + "_tp");
     }

   g_prevMouseEvt = (bool)ChartGetInteger(0, CHART_EVENT_MOUSE_MOVE);
   g_prevScroll = true;                          // état sain par défaut
   ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
   if(InpShiftChart)
     {
      g_prevShift = (bool)ChartGetInteger(0, CHART_SHIFT);
      g_prevShiftSize = ChartGetDouble(0, CHART_SHIFT_SIZE);
      int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      double pc = (cw > 0) ? 100.0 * (S(PW) + S(16)) / cw : 30.0;
      ChartSetInteger(0, CHART_SHIFT, true);
      ChartSetDouble(0, CHART_SHIFT_SIZE, MathMax(10.0, MathMin(50.0, pc)));
     }

   g_gv = "FAG_" + _Symbol + "_" + IntegerToString(InpMagic);
   g_H = 541;
   LoadPos();

   Compute();
   Draw();
   int dg = (int)SymbolInfoInteger(_Symbol, SYMBOL_DIGITS);
   if(slKeep > 0)
      ObjectSetString(0, PFX + "esl", OBJPROP_TEXT, DoubleToString(slKeep, dg));
   if(tpKeep > 0)
      ObjectSetString(0, PFX + "etp", OBJPROP_TEXT, DoubleToString(tpKeep, dg));
   Draw();

   // Aide à la conversion des heures
   int offH = ServerOffset() / 3600;
   Print("ForexAverage Gate : serveur = UTC", (offH >= 0 ? "+" : ""), offH,
         " ; Bénin = UTC+1. Référence utilisée : ", TimeToString(g_refTime, TIME_DATE | TIME_MINUTES),
         " (serveur) = ", TimeToString(ServerToBenin(g_refTime), TIME_MINUTES), " au Bénin.");
   Print("Pour 20h ou 21h du Bénin : InpRefClock = Heure du Bénin et InpRefHour = 20 ou 21. ",
         "En heure serveur, l'équivalent est l'heure du Bénin + ", offH - 1, " h.");
   if(g_chartPair < 0)
      Print("Attention : ", _Symbol, " n'est pas une des 28 paires. Préfixe = '", g_prefix, "', suffixe = '", g_suffix, "'.");

   EntInit();                                    // v1.32
   EventSetTimer(2);
   return INIT_SUCCEEDED;
  }

string DeinitTxt(const int reason)
  {
   switch(reason)
     {
      case REASON_PROGRAM:     return "l'expert s'est arrêté lui-même";
      case REASON_REMOVE:      return "retiré du graphique (à la main, ou remplacé par un autre expert posé sur ce graphique)";
      case REASON_RECOMPILE:   return "recompilé dans MetaEditor";
      case REASON_CHARTCHANGE: return "changement de symbole ou d'unité de temps";
      case REASON_CHARTCLOSE:  return "graphique fermé";
      case REASON_PARAMETERS:  return "paramètres modifiés";
      case REASON_ACCOUNT:     return "changement de compte ou reconnexion au compte";
      case REASON_TEMPLATE:    return "un modèle (template) a été appliqué au graphique";
      case REASON_INITFAILED:  return "échec au démarrage (paramètres incorrects)";
      case REASON_CLOSE:       return "MetaTrader a été fermé";
     }
   return "raison inconnue (" + IntegerToString(reason) + ")";
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   // la Garde s'arrête : on le dit clairement, avec la raison donnée par MetaTrader
   if(reason != REASON_CHARTCHANGE && reason != REASON_PARAMETERS && reason != REASON_RECOMPILE)
     {
      string why = DeinitTxt(reason);
      Print("ForexAverage Gate ARRÊTÉ : ", why, ". La Garde ne protège plus ce compte.");
      if(reason != REASON_CLOSE)
         Alert("ForexAverage Gate ARRÊTÉ : ", why, ". La Garde ne protège plus ce compte : remets-le sur un graphique.");
     }
   // conserver l'état du trading et les SL / TP lors d'un changement de timeframe
   string tmp = "FAG_tmp_" + IntegerToString(ChartID()) + "_" + _Symbol;
   if(reason == REASON_CHARTCHANGE)
     {
      GlobalVariableSet(tmp + "_trd", g_trading ? 1 : 0);
      GlobalVariableSet(tmp + "_sl", EditPrice("esl"));
      GlobalVariableSet(tmp + "_tp", EditPrice("etp"));
     }
   ObjectsDeleteAll(0, PFX);
   EntDeinit();                                  // v1.32
   ObjectsDeleteAll(0, RPFX);                    // v1.36
   ChartSetInteger(0, CHART_MOUSE_SCROLL, g_prevScroll);
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, g_prevMouseEvt);
   if(InpShiftChart)
     {
      ChartSetInteger(0, CHART_SHIFT, g_prevShift);
      ChartSetDouble(0, CHART_SHIFT_SIZE, g_prevShiftSize);
     }
   ChartRedraw();
  }

void OnTick()
  {
   // Rien ici : le calcul tourne sur le minuteur (toutes les 2 s) et à chaque clic.
  }

void OnTimer()
  {
   g_lastTimerSec = (long)TimeLocal();
   EntTimer();                                   // v1.32
   RevTimer();                                   // v1.36 : revue du trade + stop gelé
   DragWatchdog();
   Compute();
   ScanLevelAlerts();
   if(g_gN > 0)
      GardeRetry();
   if(!g_drag && NowMs() - g_lastMouseMs > 300)
      Draw();
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   // le minuteur s'est arrêté (app quittée, mise en veille) : on le relance et on remet tout à jour
   if(!g_drag && g_lastTimerSec > 0 && TimeLocal() - g_lastTimerSec > 10)
     {
      EventKillTimer();
      EventSetTimer(2);
      g_lastTimerSec = (long)TimeLocal();
      HardRefresh();
     }
   if(id == CHARTEVENT_MOUSE_MOVE)
     {
      HandleMouse((int)lparam, (int)dparam, (uint)StringToInteger(sparam));
      return;
     }
   if(RevEvent(id, sparam))                      // v1.36 : boutons de la revue du trade
      return;
   if(EntEvent(id, lparam, dparam, sparam))      // v1.32 : clic sur une zone verte / boutons du panneau d'entrée
      return;
   if(id == CHARTEVENT_OBJECT_CLICK)
     {
      if(sparam == PFX + "bbuy" || sparam == PFX + "bsell")
        {
         ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
         if(g_drag || NowMs() < g_ignoreClickUntil)
            return;                                     // un déplacement ne passe jamais d'ordre
         if(InpRiskMode)
            EntRisk(sparam == PFX + "bbuy" ? 1 : -1);          // v1.35 : gestion du risque, sans blocage
         else if(InpDuelMode)
            EntDuel(sparam == PFX + "bbuy" ? 1 : -1);          // v1.38 : le duel seul, puis le risque
         else if(InpZoneOnly && InpEntOn)
            EntFromButton(sparam == PFX + "bbuy" ? 1 : -1);    // v1.33 : seulement dans une zone verte
         else
            OnTradeClick(sparam == PFX + "bbuy" ? 1 : -1);
         return;
        }
      if(sparam == PFX + "bmaj")
        {
         ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
         HardRefresh();
         return;
        }
      if(sparam == PFX + "btrd")
        {
         g_trading = !g_trading;
         Draw();
         return;
        }
      if(sparam == PFX + "bhor")
        {
         g_horiz = !g_horiz;
         SavePos();
         Draw();
         ClampPos();
         MoveAll();
         ChartRedraw();
         return;
        }
      if(sparam == PFX + "bcol")
        {
         g_collapsed = !g_collapsed;
         SavePos();
         Draw();
         return;
        }
      if(sparam == PFX + "brst")
        {
         GlobalVariableDel(g_gv + "_x");
         GlobalVariableDel(g_gv + "_y");
         DefaultPos();
         Draw();
         MoveAll();
         ChartRedraw();
         return;
        }
      // clic sur une ligne du classement : sélection de la devise pour le détail
      int pl = StringLen(PFX);
      if(g_ready && StringSubstr(sparam, 0, pl + 3) == PFX + "row")
        {
         int r = (int)StringToInteger(StringSubstr(sparam, pl + 3, 1));
         if(r >= 0 && r < 8)
           {
            g_sel = g_order[r];
            Draw();
           }
        }
      return;
     }
   if(id == CHARTEVENT_CLICK)
     {
      if(g_collapsed || !g_ready || NowMs() < g_ignoreClickUntil)
         return;
      double dx = ((int)lparam - g_px) / g_k, dy = ((int)dparam - g_py) / g_k;
      if(dx >= 0 && dx <= PW && dy >= ROW_Y0 && dy < ROW_Y0 + ROW_H * 8)
        {
         int r = (int)((dy - ROW_Y0) / ROW_H);
         if(r >= 0 && r < 8 && g_sel != g_order[r])
           {
            g_sel = g_order[r];
            Draw();
           }
        }
      return;
     }
   if(id == CHARTEVENT_OBJECT_ENDEDIT)
     {
      Draw();                                          // nouveau SL : la taille de lot est recalculée
      return;
     }
   if(id == CHARTEVENT_CHART_CHANGE)
     {
      int ox = g_px, oy = g_py;
      ClampPos();                                      // le panneau reste entièrement visible
      if(ox != g_px || oy != g_py)
        {
         MoveAll();
         ChartRedraw();
        }
     }
  }

//==================================================================
//  GARDE : jugement de chaque position AU MOMENT DE SON OUVERTURE
//  Règles du duel seulement : grille 1x1 / 1x2 / 2x1, sens du duel, duel tenu.
//  Limite de MT5 : un ordre manuel ne peut pas être bloqué AVANT son envoi ;
//  la Garde le ferme aussitôt après (cela coûte le spread).
//  Une position acceptée n'est plus jamais touchée. Les ordres envoyés par Gate
//  lui-même sont déjà validés avant l'envoi : la Garde ne les rejuge pas.
//  Un ordre en attente est jugé quand il se déclenche (c'est son ouverture).
//==================================================================
ulong  g_gRetry[];          // positions à fermer dont la fermeture a échoué
int    g_gTries[];
string g_gWhy[];
int    g_gN = 0;

void GardeAlert(const string txt)
  {
   SetMsg("Garde : " + txt, true);
   if(InpGardePopup)
      Alert("ForexAverage Garde : ", txt);
   Print("ForexAverage Garde : ", txt);
  }

bool GardeClose(const ulong pos, const string sym, const string side, const string cas, const string reasons,
                const double vol, const double price)
  {
   bool closed = g_trade.PositionClose(pos);
   if(closed && !PositionSelectByTicket(pos))
     {
      GardeAlert(sym + " " + side + " FERMÉE : " + reasons + "Paires valides : " + ValidPairsTxt() + ".");
      LogCSV(sym, side, "GARDE FERME", cas, reasons, vol, price, 0, 0, "position fermée par la Garde");
      return true;
     }
   return false;
  }

// un ordre en attente que tu poses à la main : jugé puis remplacé par l'ordre limite sur le niveau clé (aucun spread payé)
void HandleManualPending(const ulong ticket)
  {
   if(!OrderSelect(ticket) || OrderGetInteger(ORDER_MAGIC) == InpMagic)
      return;
   ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
   int side = 0;
   if(ot == ORDER_TYPE_BUY_LIMIT || ot == ORDER_TYPE_BUY_STOP || ot == ORDER_TYPE_BUY_STOP_LIMIT)
      side = 1;
   else if(ot == ORDER_TYPE_SELL_LIMIT || ot == ORDER_TYPE_SELL_STOP || ot == ORDER_TYPE_SELL_STOP_LIMIT)
      side = -1;
   else
      return;
   string sym = OrderGetString(ORDER_SYMBOL);
   int pidx = PairIndexOfSymbol(sym);
   if(pidx < 0)
      return;
   double op = OrderGetDouble(ORDER_PRICE_OPEN), osl = OrderGetDouble(ORDER_SL), otp = OrderGetDouble(ORDER_TP), vol = OrderGetDouble(ORDER_VOLUME_INITIAL);
   string sTxt = (side > 0) ? "ACHAT" : "VENTE";
   Compute();
   string cas = "", reasons = "";
   bool hourBad = (InpGardeHours && !InpDuelMode && !TradeHourOK());
   if(hourBad)
      reasons = "hors des heures de trading; ";
   bool valid = !hourBad && g_ready && g_dataOk && Validate(pidx, side, cas, reasons);
   if(!valid)
     {
      if(!InpGardeAlertOnly && InpCloseNonValidated && g_trade.OrderDelete(ticket))
        {
         GardeAlert(sym + " " + sTxt + " (ordre en attente) SUPPRIMÉ : " + reasons);
         LogCSV(sym, sTxt, "GARDE SUPPRIME", cas, reasons, vol, op, osl, otp, "ordre en attente supprimé");
        }
      else
         GardeAlert(sym + " " + sTxt + " (ordre en attente) HORS RÈGLES : " + reasons);
      Draw();
      return;
     }
   LimitPlan R;
   MakeLimit(sym, side, osl, otp, R);
   if(!R.ok)
     {
      GardeAlert(sym + " " + sTxt + " : conversion impossible (" + R.why + "), ordre laissé tel quel.");
      return;
     }
   if((ot == ORDER_TYPE_BUY_LIMIT || ot == ORDER_TYPE_SELL_LIMIT) && MathAbs(op - R.lvl) <= PipSz(sym) && MathAbs(vol - R.lot) < 1e-8)
     {
      SetMsg("Garde : " + sym + " " + sTxt + " limite déjà sur " + R.lvlName, false);
      return;
     }
   if(!g_trade.OrderDelete(ticket))
     {
      GardeAlert(sym + " " + sTxt + " : impossible de remplacer l'ordre (" + g_trade.ResultRetcodeDescription() + ").");
      return;
     }
   bool ok2 = SendLimit(sym, side, R, "converti");
   GardeAlert(sym + " " + sTxt + " converti en ordre LIMITE " + LimitTxt(R, sym) + (ok2 ? "" : " · REJETÉ : " + g_trade.ResultRetcodeDescription()));
   LogCSV(sym, sTxt, "GARDE CONVERTI", cas, "", R.lot, R.lvl, R.sl, R.tp, ok2 ? "ordre en attente remplacé" : "remplacement rejeté");
   Draw();
  }

void OnTradeTransaction(const MqlTradeTransaction &trans, const MqlTradeRequest &request, const MqlTradeResult &result)
  {
   // v1.38 : si l'EA ForexAverage Garde tourne, c'est elle qui juge (pas de double fermeture, pas de double alerte)
   if(GlobalVariableCheck("FAGD_beat") && TimeLocal() - (datetime)(long)GlobalVariableGet("FAGD_beat") <= 10)
      return;
   if(InpRiskMode)                                          // v1.35 : mode gestion du risque, la GARDE ne ferme ni ne supprime rien
      return;
   if(InpConvertManual && trans.type == TRADE_TRANSACTION_ORDER_ADD && trans.order > 0)
     {
      HandleManualPending(trans.order);
      return;
     }
   if(!InpCloseNonValidated)
      return;
   if(trans.type != TRADE_TRANSACTION_DEAL_ADD || trans.deal == 0)
      return;
   ulong deal = trans.deal;
   if(!HistoryDealSelect(deal))
      return;
   if(HistoryDealGetInteger(deal, DEAL_ENTRY) != DEAL_ENTRY_IN)
      return;
   if(HistoryDealGetInteger(deal, DEAL_MAGIC) == InpMagic)
      return;                                     // ordre de Gate : déjà validé avant l'envoi
   // position issue d'un ordre en attente (déjà jugé quand il a été posé) : pas d'annulation, on la laisse
   ulong ord = (ulong)HistoryDealGetInteger(deal, DEAL_ORDER);
   if(ord > 0 && HistoryOrderSelect(ord))
     {
      ENUM_ORDER_TYPE hot = (ENUM_ORDER_TYPE)HistoryOrderGetInteger(ord, ORDER_TYPE);
      if(hot != ORDER_TYPE_BUY && hot != ORDER_TYPE_SELL)
         return;
     }
   long dtype = HistoryDealGetInteger(deal, DEAL_TYPE);
   if(dtype != DEAL_TYPE_BUY && dtype != DEAL_TYPE_SELL)
      return;
   string sym = HistoryDealGetString(deal, DEAL_SYMBOL);
   int pidx = PairIndexOfSymbol(sym);
   if(pidx < 0)
      return;                                     // or, indices... : pas concernés
   int side = (dtype == DEAL_TYPE_BUY) ? 1 : -1;
   string sTxt = side > 0 ? "ACHAT" : "VENTE";
   double vol = HistoryDealGetDouble(deal, DEAL_VOLUME), price = HistoryDealGetDouble(deal, DEAL_PRICE);
   Compute();                                     // le classement de cette seconde-là
   string cas = "", reasons = "";
   // heure interdite : on ferme sans regarder le duel (rollover, spreads larges, duel pas encore formé)
   bool hourBad = (InpGardeHours && !InpDuelMode && !TradeHourOK());
   if(hourBad)
      reasons = "ouverte hors des heures de trading (pas d'entrée de 23h à " + IntegerToString(InpTradeFromH) + "h00, heure du Bénin); ";
   // jamais de fermeture à l'aveugle
   if(!hourBad && (!g_ready || !g_dataOk))
     {
      GardeAlert(sym + " " + sTxt + " NON JUGÉE : " + (g_dataLong == "" ? "données indisponibles" : g_dataLong) + ". Vérifie toi-même.");
      LogCSV(sym, sTxt, "GARDE NON JUGEE", "", g_dataLong, vol, price, 0, 0, "laissée ouverte (données manquantes)");
      Draw();
      return;
     }
   // le duel seul décide : on juge la paire et le sens, sans les données « fraîches » déjà vérifiées
   if(!hourBad && Validate(pidx, side, cas, reasons))
     {
      // ordre au marché passé à la main : MT5 l'a déjà exécuté. On le ferme et on le remplace par l'ordre limite.
      if(InpConvertManual)
        {
         ulong cpos = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
         double psl = 0, ptp = 0;
         if(PositionSelectByTicket(cpos))
           {
            psl = PositionGetDouble(POSITION_SL);
            ptp = PositionGetDouble(POSITION_TP);
           }
         LimitPlan R;
         MakeLimit(sym, side, psl, ptp, R);
         if(R.ok && g_trade.PositionClose(cpos))
           {
            bool s2 = SendLimit(sym, side, R, "converti");
            GardeAlert(sym + " " + sTxt + " au marché converti en ordre LIMITE " + LimitTxt(R, sym) + (s2 ? "" : " · REJETÉ : " + g_trade.ResultRetcodeDescription()));
            LogCSV(sym, sTxt, "GARDE CONVERTI", cas, "", R.lot, R.lvl, R.sl, R.tp, s2 ? "position fermée, ordre limite placé" : "position fermée, ordre limite rejeté");
            Draw();
            return;
           }
        }
      SetMsg("Garde : " + sym + " " + sTxt + " conforme (" + cas + ")", false);
      LogCSV(sym, sTxt, "GARDE ACCEPTE", cas, "", vol, price, 0, 0, "position gardée");
      Draw();
      return;
     }
   ulong pos = (ulong)HistoryDealGetInteger(deal, DEAL_POSITION_ID);
   if(InpGardeAlertOnly)
     {
      GardeAlert(sym + " " + sTxt + " HORS RÈGLES (non fermée, mode essai) : " + reasons + "Paires valides : " + ValidPairsTxt() + ".");
      LogCSV(sym, sTxt, "GARDE ALERTE", cas, reasons, vol, price, 0, 0, "laissée ouverte (mode essai)");
      Draw();
      return;
     }
   if(!GardeClose(pos, sym, sTxt, cas, reasons, vol, price))
     {
      // nouvel essai à chaque passage du minuteur
      ArrayResize(g_gRetry, g_gN + 1, 8);
      ArrayResize(g_gTries, g_gN + 1, 8);
      ArrayResize(g_gWhy, g_gN + 1, 8);
      g_gRetry[g_gN] = pos;
      g_gTries[g_gN] = 1;
      g_gWhy[g_gN] = cas + "|" + reasons;
      g_gN++;
     }
   Draw();
  }

// appelé par le minuteur : réessaie les fermetures qui ont échoué
void GardeRetry()
  {
   for(int i = g_gN - 1; i >= 0; i--)
     {
      bool done = true;
      if(PositionSelectByTicket(g_gRetry[i]))
        {
         string sym = PositionGetString(POSITION_SYMBOL);
         string sTxt = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? "ACHAT" : "VENTE";
         string parts[];
         StringSplit(g_gWhy[i], '|', parts);
         string cas = ArraySize(parts) > 0 ? parts[0] : "", why = ArraySize(parts) > 1 ? parts[1] : "";
         if(!GardeClose(g_gRetry[i], sym, sTxt, cas, why, PositionGetDouble(POSITION_VOLUME), PositionGetDouble(POSITION_PRICE_OPEN)))
           {
            g_gTries[i]++;
            done = false;
            if(g_gTries[i] >= 15)
              {
               string err = g_trade.ResultRetcodeDescription();
               GardeAlert("impossible de fermer " + sym + " (" + err + "). Ferme-la toi-même. " + why);
               LogCSV(sym, sTxt, "GARDE ECHEC", cas, why, 0, 0, 0, 0, err);
               done = true;
              }
           }
        }
      if(done)
        {
         for(int k = i; k < g_gN - 1; k++)
           {
            g_gRetry[k] = g_gRetry[k + 1];
            g_gTries[k] = g_gTries[k + 1];
            g_gWhy[k] = g_gWhy[k + 1];
           }
         g_gN--;
        }
     }
  }
//+------------------------------------------------------------------+
