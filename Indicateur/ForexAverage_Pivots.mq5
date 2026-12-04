//+------------------------------------------------------------------+
//|                                        ForexAverage_Pivots.mq5   |
//|  Pivots × Carburant : à chaque pivot, le prix a-t-il assez de    |
//|  carburant pour aller au suivant ?                               |
//|  Duel x/7 (même moteur que le Gate, le Momentum, le Rotation et  |
//|  l'Historique) -> grille 1×1 / 1×2 / 2×1 -> pivots classiques,   |
//|  ADR 15, carburant M5 (MACD, RSI, ROC), étirement à la MM50,     |
//|  retest, verdict.                                                |
//|  1.08 : radar d'ancrage 1×(8,7,6) et (2,3)×8 avec 7 critères.    |
//|  Outil d'analyse : aucun ordre n'est passé.                      |
//+------------------------------------------------------------------+
#property copyright "Forex Average LLC"
#property version   "1.17"
#property description "Pivots × Carburant : pivots, ADR 15, carburant M5, étirement MM50, retest et verdict. Aucun ordre."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

#include <Generic\HashMap.mqh>

//==================================================================
//  PARAMÈTRES
//==================================================================
enum ENUM_REF_CLOCK
  {
   REF_BENIN,     // Heure du Bénin (UTC+1)
   REF_SERVER     // Heure du serveur
  };

enum ENUM_SRV_OFFSET
  {
   SRV_EET_US,    // GMT+2 hiver / GMT+3 été (la plupart des courtiers)
   SRV_MANUAL,    // Décalage fixe (réglage ci-dessous)
   SRV_PC         // Horloge du PC (ancien mode)
  };

enum ENUM_REF_MODE
  {
   REF_COURTIER,  // Ouverture du jour du courtier (automatique)
   REF_HORLOGE    // Heure fixe (réglages ci-dessous)
  };

enum ENUM_MM_TYPE
  {
   MM_EMA,        // Exponentielle (EMA)
   MM_SMA         // Simple (SMA)
  };

input group "=== Référence des duels ==="
input ENUM_REF_MODE  InpRefMode    = REF_HORLOGE;  // Référence (v1.16 : 23h Bénin, comme Devises)
input ENUM_REF_CLOCK InpRefClock   = REF_BENIN;    // Horloge (mode heure fixe)
input int            InpRefHour    = 23;           // Heure de référence (mode heure fixe)

input group "=== Symboles ==="
input string InpSymbolPrefix = "";    // Préfixe des symboles du courtier
input string InpSymbolSuffix = "";    // Suffixe des symboles (vide = détection auto)
input int    InpMaxStaleSec  = 60;    // Âge maximum d'un tick (secondes)
input ENUM_SRV_OFFSET InpSrvOffset = SRV_EET_US; // Décalage GMT du serveur du courtier
input int    InpSrvGmtHours  = 2;     // Décalage fixe en heures (si « manuel »)

input group "=== Rejeu (cas de test) ==="
input bool     InpReplay     = false;                 // Rejouer une heure passée (sans regarder la suite)
input string   InpReplayAt   = "2026.11.18 03:05";    // Heure du rejeu, heure du Bénin (AAAA.MM.JJ HH:MM)

input group "=== Pivots et retest ==="
input bool   InpDrawPivots   = true;  // Tracer les pivots du jour sur le graphique
input int    InpRetestBars   = 36;    // Recherche de la dernière cassure (bougies M5, 36 = 3 h)

input group "=== ADR (budget de pips) ==="
input int    InpAdrDays      = 15;    // Jours ouvrables complets pour l'ADR
input int    InpAdrWide      = 50;    // % consommé : large marge en dessous
input int    InpAdrOk        = 80;    // % consommé : correct jusqu'ici
input int    InpAdrFull      = 100;   // % consommé : prudence jusqu'ici, journée pleine au-delà

input group "=== Carburant M5 ==="
input int    InpMacdFast     = 12;    // MACD rapide
input int    InpMacdSlow     = 26;    // MACD lente
input int    InpMacdSig      = 9;     // MACD signal
input int    InpRsiPer       = 14;    // RSI période
input double InpRsiHigh      = 70;    // RSI surachat
input double InpRsiMid       = 50;    // RSI milieu
input double InpRsiLow       = 30;    // RSI survente
input int    InpRocPer       = 21;    // ROC période
input bool   InpUseDiv       = true;  // Compter les divergences dans le score
input int    InpDivBars      = 80;    // Divergence : bougies étudiées
input int    InpDivRecent    = 15;    // Divergence : dernier sommet au plus tard il y a N bougies
input int    InpFractal      = 2;     // Divergence : bougies de chaque côté d'un sommet
input double InpDivTolPct    = 5.0;   // Divergence : tolérance « sommet égal » (%)
input int    InpScoreGo      = 2;     // Score de continuation (au moins)
input int    InpScoreExit    = -1;    // Score d'épuisement (au plus)

input group "=== Étirement (distance à la moyenne mobile) ==="
input int          InpMaPeriod  = 50;     // Période de la moyenne mobile
input ENUM_MM_TYPE InpMaType    = MM_EMA; // Type de moyenne mobile
input int          InpAtrPer    = 14;     // ATR période
input double       InpStretch1  = 1.0;    // Étiré à partir de (en ATR)
input double       InpStretch2  = 2.0;    // Très étiré à partir de (en ATR)
input int          InpStatBars  = 3000;   // Bougies M5 étudiées pour la fréquence de correction
input int          InpCorrBars  = 12;     // Délai de la correction (bougies M5, 12 = 1 h)
input double       InpCorrFrac  = 0.5;    // Correction = retour d'au moins cette part de l'écart
input double       InpBucket    = 0.25;   // Écarts comparables : ± cette valeur (en ATR)

input group "=== Contraintes du groupe ==="
input bool   InpShowGroups   = true;  // Afficher les 7 paires de la forte et de la faible
input bool   InpUsePrevHL    = true;  // Niveaux : ajouter le plus haut / plus bas de la veille
input double InpWallAtr      = 0.3;   // « Au mur » : prochain niveau à moins de (ATR M15)
input bool   InpUseOpens     = true;  // Niveaux : ouvertures du jour, de la semaine et du mois

input group "=== Séances (heure du Bénin) ==="
input double InpTokyoOpen    = 1.0;   // Ouverture de Tokyo (heure décimale : 1.0 = 01h00)
input double InpLondonOpen   = 9.0;   // Ouverture de Londres (9.0 = 09h00)
input double InpNyOpen       = 14.5;  // Ouverture de New York (14.5 = 14h30)
input int    InpSessWarn     = 30;    // Zone de risque autour d'une ouverture (minutes)

enum ENUM_AL_SCOPE
  {
   AL_CHART,      // Paire du graphique seulement
   AL_GRID        // Paire du graphique + les 3 paires de la grille
  };

input group "=== Alertes (popup) ==="
input bool          InpAlertOn       = true;     // Alertes activées
input ENUM_AL_SCOPE InpAlertScope    = AL_GRID;  // Paires surveillées
input bool          InpAlertBreak    = true;     // Alerte quand un niveau est cassé (clôture M5)
input bool          InpAlertTouch    = true;     // Alerte quand un niveau est touché
input double        InpTouchPips     = 2.0;      // « Touché » : à moins de (pips)
input bool          InpAlertDecision = true;     // Alerte quand la décision passe à 7/7
input bool          InpAlertPopup    = true;     // Fenêtre popup avec son (sinon : seulement dans le panneau)

input group "=== Décision (étude des 1×1) ==="
input int    InpWeakAgeMin   = 60;               // La faible doit être en bas depuis au moins (min)
input string InpGoodHours    = "3-6,9-12,15-20"; // Bonnes fenêtres d'entrée (heure du Bénin, a-b = de a h à b h)
input string InpBadHours     = "22-3";           // Turbulence : pas d'entrée (heure du Bénin)

input group "=== Radar d'ancrage (n°1 et n°8) ==="
input bool   InpShowAnchor   = true;  // Afficher le radar 1×8, 1×7, 1×6, 2×8, 3×8
input double InpAncMaxDone   = 60;    // Paire trop avancée au-delà de (% de l'ADR fait depuis l'ouverture)
input bool   InpAlertAnchor  = true;  // Alerte quand un candidat du radar remplit les 7 critères

input group "=== Fenêtre sans nouvelle entrée (heure du Bénin) ==="
input int    InpNoEntryFrom  = 23;    // Début (heure)
input int    InpNoEntryTo    = 2;     // Fin (heure)

input group "=== Affichage ==="
input bool   InpShowPanel    = true;              // Afficher le panneau
input bool   InpDockAnalyste = true;              // v1.16 : s'afficher dans l'onglet PIVOTS du panneau Analyste (même place)
input bool   InpInnerSwap    = false;             // v1.16 : départager n°1/n°2 et n°7/n°8 par leur duel direct (false = comme Devises)
input ENUM_BASE_CORNER InpPanelCorner = CORNER_RIGHT_UPPER; // Coin de départ
input int    InpPanelX       = -1;    // Position X de départ (-1 = automatique)
input int    InpPanelY       = -1;    // Position Y de départ (-1 = automatique)
input int    InpPanelScale   = 100;   // Taille du panneau en % (70 à 150)

//==================================================================
//  STYLE (famille ForexAverage)
//==================================================================
#define C_BG         C'0x0F,0x13,0x1A'
#define C_HEAD       C'0x15,0x1A,0x22'
#define C_HEAD_DRAG  C'0x1E,0x27,0x33'
#define C_LINE       C'0x26,0x2D,0x38'
#define C_CTL        C'0x2F,0x37,0x44'
#define C_FRAME_DRAG C'0x9A,0xA4,0xB2'
#define C_PRICE      C'0x24,0x30,0x49'
#define C_T1         C'0xE8,0xEC,0xF2'
#define C_T2         C'0x9A,0xA4,0xB2'
#define C_T3         C'0x7A,0x84,0x94'
#define C_T4         C'0x4A,0x52,0x60'
#define C_BULL       C'0x22,0xC3,0x8E'
#define C_BULL_BG    C'0x0F,0x2E,0x24'
#define C_BULL_BD    C'0x1F,0x5C,0x47'
#define C_BEAR       C'0xFF,0x5C,0x5C'
#define C_BEAR_BG    C'0x3A,0x15,0x17'
#define C_BEAR2_BG   C'0x24,0x15,0x1A'
#define C_BEAR_BD    C'0x6B,0x2A,0x2C'
#define C_WARN       C'0xF2,0xB3,0x3D'
#define C_WARN_BG    C'0x3A,0x2C,0x0E'
#define C_BLUE       C'0x5B,0x9D,0xF0'

#define FONT_TXT   "Segoe UI"
#define FONT_BOLD  "Segoe UI Semibold"
#define FONT_NUM   "Consolas"
#define FONT_NUMB  "Consolas Bold"
#define FONT_SYM   "Segoe UI Symbol"

#define PW        760      // largeur du panneau (px de la planche), format large
#define XL        12       // bord gauche du contenu
#define XR        750      // bord droit du contenu
#define HDR       62       // hauteur de l'en-tête
#define PFX       "FAP_"   // objets du panneau
#define PFXL      "FAPL_"  // lignes des pivots
#define NSEC      11       // sections repliables
#define RK_MAX    37       // pas M5 gardés pour l'âge des rangs (3 h)
#define Z_MAX     24
#define Z_FOLD    10

string G_DN = "", G_ST = "";

//==================================================================
//  MOTEUR DU DUEL (identique aux autres outils)
//==================================================================
string CCY[8] = {"EUR","GBP","AUD","NZD","USD","CAD","CHF","JPY"};

struct PairInfo
  {
   string   name;
   string   sym;
   int      b;
   int      q;
   bool     exists;
  };

PairInfo g_p[28];
int      g_pi[8][8];
string   g_prefix = "", g_suffix = "";
int      g_cp = -1;                 // paire du graphique parmi les 28 (-1 = aucune)

double   g_pct[28];
int      g_wins[8];
double   g_avg[8];
int      g_order[8];
int      g_rankOf[8];
bool     g_duelReady = false;
bool     g_dataOk = true;
int      g_duelLoaded = 0;

// grille
int      g_gS[3], g_gW[3];
string   g_gName[3] = {"1×1", "1×2", "2×1"};
int      g_inGrid = -1;             // 0, 1, 2 ou -1
int      g_dir = 1;                 // +1 achat, -1 vente
int      g_strong = -1, g_weak = -1;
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

bool     g_duelHeld = false;

// analyse de la paire du graphique
MqlRates g_r[];
int      g_n = 0;
datetime g_keyT = 0;
datetime g_loadT = 0;               // instant de la dernière recopie des bougies
datetime g_duelT = 0;               // instant du dernier duel calculé (rejeu)
datetime g_m15Key = 0;              // dernière bougie M15 étudiée
double   g_ma15Last = 0, g_atr15Last = 0;
datetime g_stKeyT = 0;              // cache de l'étude de correction
int      g_stKeyDir = 0;
double   g_stKeyD = -999;
bool     g_replayDone = false;      // rejeu calculé : plus rien à refaire

// contraintes du groupe : niveaux de chaque paire (mis en cache par jour et par bougie M15)
string   LV9[12] = {"S3","S2","S1","P","R1","R2","R3","H veille","B veille","Ouv. jour","Ouv. sem.","Ouv. mois"};
datetime g_cDay[28];
double   g_cLv[28][12];
double   g_cAdr[28];
datetime g_cM15[28];
double   g_cAtr15[28];

struct GroupRow
  {
   int      p;          // paire
   int      dir;        // +1 la paire doit monter, -1 baisser (selon la devise du groupe)
   int      lvl;        // prochain niveau dans le sens (-1 aucun)
   double   dist;       // distance au prochain niveau (pips)
   double   distAtr;    // idem en ATR M15
   double   adrPct;     // % de l'ADR consommé
   double   margin;     // marge ADR dans le sens (pips)
   int      state;      // -1 données, 0 libre, 1 au mur, 2 hors budget, 3 duel perdu
  };
GroupRow g_gr[2][7];
int      g_gCcy[2], g_gSide[2], g_gBest[2];
int      g_gFree[2], g_gWall[2], g_gOut[2], g_gLost[2];
bool     g_grOk = false;
bool     g_grAll = false;

// scénarios
struct Scen
  {
   string   key;
   string   name;
   int      ok;
   int      tot;
   string   pro;
   string   con;
   string   l1;
   string   l2;
   color    col;
  };
Scen     g_sc[4];
int      g_scN = 0;
int      g_scOrd[4];
string   g_sess = "", g_sessRisk = "";

// décision
int      g_rkH[RK_MAX][8];
int      g_rkN = 0;
datetime g_rkKey = 0;
int      g_alFv[4], g_alMv[4];
int      g_alF = 0, g_alM = 0;
bool     g_alOk = false;
datetime g_alKey = 0;
bool     g_crOk[8];
string   g_crTxt[8];
int      g_crN = 0, g_crOkN = 0;
string   g_decTitle = "EN CHARGEMENT", g_decObj = "";
color    g_decCol = C_T3;

// radar d'ancrage
struct AnchorRow
  {
   string   name;       // 1×8, 1×7...
   int      sR, wR;     // rangs (0 = n°1, 7 = n°8)
   int      S, W, p, dir;
   bool     ok;
   double   done;       // % de l'ADR fait depuis l'ouverture du jour, dans le sens
   double   adrPct;
   int      lvl;
   double   dist, distAtr, margin;
   int      room;       // 0 libre, 1 au mur, 2 hors budget
   bool     alOk;
   int      f, m;
   int      wAge, sAgo;
   int      brk, brkLvl;
   int      crOk;
   string   miss;
  };
AnchorRow g_an[5];
int      g_anN = 0;
int      g_anOrd[5];
bool     g_anOk = false;
bool     g_anFull[5];
datetime g_anAlKey[28];
int      g_anFv[28][4], g_anMv[28][4];
datetime g_brKey[28][2];
int      g_brLvl[28][2], g_brMin[28][2];

// alertes
#define AL_LOG 4
string   g_alLog[AL_LOG];
int      g_alLogN = 0;
bool     g_alArmed[28][12];
int      g_alBroke[28][12];
datetime g_alBarT[28];
datetime g_alDay[28];
bool     g_alInit[28];
bool     g_alDecLast = false;
datetime g_linesDay = 0;            // pivots déjà tracés pour ce jour
double   g_linesP = 0;
double   g_ma[], g_atr[], g_macd[], g_sig[], g_rsi[], g_roc[];
bool     g_anaOk = false;
string   g_anaMsg = "";
double   g_price = 0;

string   LV_NAME[7] = {"S3","S2","S1","P","R1","R2","R3"};
double   g_lv[7];
double   g_xl[5];                   // haut veille, bas veille, ouverture jour, semaine, mois
datetime g_xt[5];
double   g_L[12];                   // niveaux actifs de la paire du graphique, du plus bas au plus haut
string   g_LN[12];
int      g_LK[12];                  // 0-6 pivots, 7 H veille, 8 B veille, 9 ouv. jour, 10 ouv. semaine, 11 ouv. mois
int      g_Ln = 0;
bool     g_pivOk = false;
datetime g_dayT = 0, g_prevDayT = 0;
double   g_adr = 0;
int      g_adrN = 0;
double   g_dayHi = 0, g_dayLo = 0;
double   g_adrPct = 0, g_margin = 0;
int      g_next = -1, g_behind = -1;
double   g_distNext = 0;
bool     g_inBudget = false;

int      g_sMacd = 0, g_sRsi = 0, g_sRoc = 0, g_score = 0;
string   g_tMacd = "", g_tRsi = "", g_tRoc = "";

int      g_rtState = 0;             // 0 aucune cassure, 1 tenue, 2 fausse
int      g_rtLvl = -1;
datetime g_rtTime = 0;
double   g_rtClose = 0;

double   g_ma5 = 0, g_d5 = 0, g_gap5 = 0;
double   g_ma15 = 0, g_d15 = 0, g_gap15 = 0;
bool     g_m15Ok = false;
int      g_stN = 0, g_stK = 0;

string   g_vTitle = "CHARGEMENT", g_vL1 = "", g_vL2 = "", g_vL3 = "", g_vL4 = "", g_vL5 = "";
color    g_vCol = C_T3;
datetime g_evalT = 0;

// panneau
bool     g_collapsed = false;
bool     g_fold[NSEC];
double   g_k  = 1.0;
int      g_px = 0, g_py = 0;
int      g_H  = 600;
bool     g_drag = false, g_dragMoved = false, g_prevLeft = false;
int      g_dragDX = 0, g_dragDY = 0;
ulong    g_ignoreClickUntil = 0;
ulong    g_lastMouseMs = 0, g_lastMoveMs = 0;
long     g_lastTimerSec = 0;
string   g_gv = "";
int      g_scaleAdj = 0;            // v1.12 : boutons A− / A+ (taille du panneau, mémorisée par graphique)
bool     g_prevScroll = true, g_prevMouseEvt = false;
int      g_zN = 0;
int      g_zX[Z_MAX], g_zY[Z_MAX], g_zW[Z_MAX], g_zH[Z_MAX], g_zId[Z_MAX];
int      g_pressX = 0, g_pressY = 0;

string   g_objName[];
int      g_objRX[], g_objRY[];
bool     g_objUsed[];
bool     g_objHidden[];
CHashMap<string, int> g_objMap;
long     g_oI[];
string   g_oS[];
bool     g_dirty = false;
bool     g_dockHidden = false;   // v1.16 : caché derrière un autre onglet de l'Analyste
bool     Docked();
bool     DockSync(const bool redraw = true);
// deux panneaux sur le même graphique (Pivots = 1, Historique = 2) : un seul est « devant »
#define ME_ID     1
#define OTHER_ID  2
#define OTHER_PFX "FAH_"
bool     g_newBehind = false;
string FrontGV() { return "FA_front_" + IntegerToString((long)ChartID()); }
string AskGV(const int id) { return "FA_refront_" + IntegerToString(id) + "_" + IntegerToString((long)ChartID()); }
int FrontId() { return GlobalVariableCheck(FrontGV()) ? (int)GlobalVariableGet(FrontGV()) : 0; }
void SetFront() { GlobalVariableSet(FrontGV(), ME_ID); }
// l'autre panneau est devant et couvre ce point : le clic est pour lui, pas pour nous
bool OtherCovers(const int mx, const int my)
  {
   if(FrontId() != OTHER_ID)
      return false;
   string n = OTHER_PFX + "bg";
   if(ObjectFind(0, n) < 0)
      return false;
   if(ObjectGetInteger(0, n, OBJPROP_TIMEFRAMES) == OBJ_NO_PERIODS)
      return false;
   long x = ObjectGetInteger(0, n, OBJPROP_XDISTANCE), y = ObjectGetInteger(0, n, OBJPROP_YDISTANCE);
   long w = ObjectGetInteger(0, n, OBJPROP_XSIZE), h = ObjectGetInteger(0, n, OBJPROP_YSIZE);
   return (mx >= x && mx < x + w && my >= y && my < y + h);
  }
int      g_objN = 0;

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

string SNum(double v, int digits)
  {
   return (v > 0 ? "+" : "") + Num(v, digits);
  }

string Px(double v) { return Num(v, _Digits); }

double Pip()
  {
   if(_Digits == 3 || _Digits == 5)
      return _Point * 10.0;
   return _Point;
  }

int Dow(datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return d.day_of_week;
  }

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

datetime ServerToBenin(datetime t) { return t - ServerOffset() + 3600; }

datetime AlignM5(datetime t) { return t - (t % 300); }

// instant étudié : maintenant, ou l'heure du rejeu (bougies clôturées avant cet instant seulement)
datetime EvalTime()
  {
   if(!InpReplay)
      return TimeTradeServer();
   // l'heure est saisie en texte : aucune conversion de fuseau par la fenêtre des réglages
   string s = InpReplayAt;
   StringTrimLeft(s);
   StringTrimRight(s);
   StringReplace(s, "h", ":");
   StringReplace(s, "/", ".");
   datetime b = StringToTime(s);
   if(b <= 0)
      return TimeTradeServer();
   return AlignM5(b - 3600 + ServerOffset());
  }

void BuildPairs()
  {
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
         g_p[n].exists = SymbolSelect(g_p[n].sym, true);
         g_pi[i][j] = n;
         g_pi[j][i] = n;
         n++;
        }
   for(int i = 0; i < 8; i++)
      g_pi[i][i] = 0;
   // paire du graphique
   g_cp = -1;
   string up2 = _Symbol;
   StringToUpper(up2);
   for(int i = 0; i < 28; i++)
      if(g_p[i].sym == _Symbol)
         g_cp = i;
   if(g_cp < 0)
      for(int i = 0; i < 28; i++)
         if(StringFind(up2, g_p[i].name) >= 0)
           {
            g_cp = i;
            break;
           }
  }

datetime RefTimeAt(datetime nowSrv)
  {
   if(InpRefMode == REF_COURTIER)
      return nowSrv - (datetime)((ulong)nowSrv % 86400);
   int off = ServerOffset();
   MqlDateTime d;
   if(InpRefClock == REF_BENIN)
     {
      datetime nb = nowSrv - off + 3600;
      TimeToStruct(nb, d);
      d.hour = InpRefHour;
      d.min = 0;
      d.sec = 0;
      datetime rb = StructToTime(d);
      if(rb > nb)
         rb -= 86400;
      return rb - 3600 + off;
     }
   TimeToStruct(nowSrv, d);
   d.hour = InpRefHour;
   d.min = 0;
   d.sec = 0;
   datetime rs = StructToTime(d);
   if(rs > nowSrv)
      rs -= 86400;
   return rs;
  }

void RankFrom(const double &pct[], int &w[], double &av[], int &ord[])
  {
   for(int a = 0; a < 8; a++)
     {
      int ww = 0;
      double sum = 0;
      for(int b = 0; b < 8; b++)
        {
         if(a == b)
            continue;
         int i = g_pi[a][b];
         double v = (g_p[i].b == a) ? pct[i] : -pct[i];
         if(v > 0)
            ww++;
         sum += v;
        }
      w[a] = ww;
      av[a] = sum / 7.0;
      ord[a] = a;
     }
   for(int i = 0; i < 7; i++)
      for(int j = 0; j < 7 - i; j++)
        {
         int x = ord[j], y = ord[j + 1];
         if(w[y] > w[x] || (w[y] == w[x] && av[y] > av[x]))
           {
            ord[j] = y;
            ord[j + 1] = x;
           }
        }
   if(!InpInnerSwap)                       // v1.16 : même classement que Devises (x/7 puis moyenne)
      return;
   int i01 = g_pi[ord[0]][ord[1]];
   double v01 = (g_p[i01].b == ord[0]) ? pct[i01] : -pct[i01];
   if(v01 < 0)
     {
      int t1 = ord[0];
      ord[0] = ord[1];
      ord[1] = t1;
     }
   int i76 = g_pi[ord[7]][ord[6]];
   double v76 = (g_p[i76].b == ord[7]) ? pct[i76] : -pct[i76];
   if(v76 > 0)
     {
      int t2 = ord[7];
      ord[7] = ord[6];
      ord[6] = t2;
     }
  }

// prix de la paire à l'instant étudié
double PairPrice(const int p, const datetime T, bool &fresh)
  {
   fresh = true;
   if(!InpReplay)
     {
      MqlTick t;
      if(SymbolInfoTick(g_p[p].sym, t) && t.bid > 0)
        {
         fresh = ((long)(TimeTradeServer() - t.time) <= InpMaxStaleSec);
         return t.bid;
        }
      return 0;
     }
   MqlRates x[];
   int n = CopyRates(g_p[p].sym, PERIOD_M5, T - 300, 1, x);
   if(n != 1 || x[0].time < T - 3 * 86400)
      return 0;
   return x[0].close;
  }

// référence de la paire : ouverture D1 du courtier, ou clôture avant l'heure fixe
double PairRef(const int p, const datetime T)
  {
   if(InpRefMode == REF_COURTIER)
     {
      int sh = iBarShift(g_p[p].sym, PERIOD_D1, T, false);
      if(sh < 0)
        {
         MqlRates tmp[];
         CopyRates(g_p[p].sym, PERIOD_D1, 0, 2, tmp);
         return 0;
        }
      return iOpen(g_p[p].sym, PERIOD_D1, sh);
     }
   datetime rt = RefTimeAt(T);
   MqlRates r[];
   int n = CopyRates(g_p[p].sym, PERIOD_M5, rt - 1, 1, r);
   if(n != 1 || r[0].time >= rt || r[0].time < rt - 4 * 86400 || r[0].close <= 0)
      return 0;
   return r[0].close;
  }

void ComputeDuel(const datetime T)
  {
   if(InpReplay && g_duelReady && g_duelT == T)     // rejeu : le duel de cet instant ne change plus
      return;
   int ok = 0, fresh = 0;
   for(int p = 0; p < 28; p++)
     {
      g_pct[p] = 0;
      if(!g_p[p].exists)
         continue;
      bool fr = true;
      double ref = PairRef(p, T);
      double px = PairPrice(p, T, fr);
      if(ref <= 0 || px <= 0)
         continue;
      g_pct[p] = (px / ref - 1.0) * 100.0;
      ok++;
      if(fr)
         fresh++;
     }
   g_duelLoaded = ok;
   g_duelReady = (ok == 28);
   g_dataOk = (fresh == 28);
   if(!g_duelReady)
      return;
   g_duelT = T;
   RankFrom(g_pct, g_wins, g_avg, g_order);
   for(int r = 0; r < 8; r++)
      g_rankOf[g_order[r]] = r;
  }

void ComputeGrid()
  {
   g_inGrid = -1;
   g_strong = -1;
   g_weak = -1;
   g_duelHeld = false;
   if(g_cp >= 0)
      g_dir = (g_pct[g_cp] >= 0) ? 1 : -1;     // repli quand la paire est hors grille
   if(!g_duelReady)
      return;
   g_gS[0] = g_order[0]; g_gW[0] = g_order[7];
   g_gS[1] = g_order[0]; g_gW[1] = g_order[6];
   g_gS[2] = g_order[1]; g_gW[2] = g_order[7];
   if(g_cp < 0)
      return;
   int b = g_p[g_cp].b, q = g_p[g_cp].q;
   for(int k = 0; k < 3; k++)
     {
      if((b == g_gS[k] && q == g_gW[k]) || (q == g_gS[k] && b == g_gW[k]))
        {
         g_inGrid = k;
         g_dir = (b == g_gS[k]) ? 1 : -1;
         break;
        }
     }
   g_strong = (g_dir > 0) ? b : q;
   g_weak   = (g_dir > 0) ? q : b;
   g_duelHeld = (g_wins[g_strong] >= 6 && g_wins[g_weak] <= 1);
  }

//==================================================================
//  CALCULS DES OSCILLATEURS (sur les bougies chargées, sans regarder la suite)
//==================================================================
void Ema(const double &src[], const int n, const int per, double &out[])
  {
   ArrayResize(out, n);
   if(n <= 0)
      return;
   double k = 2.0 / (per + 1.0);
   out[0] = src[0];
   for(int i = 1; i < n; i++)
      out[i] = out[i - 1] + k * (src[i] - out[i - 1]);
  }

void Sma(const double &src[], const int n, const int per, double &out[])
  {
   ArrayResize(out, n);
   double sum = 0;
   for(int i = 0; i < n; i++)
     {
      sum += src[i];
      if(i >= per)
         sum -= src[i - per];
      out[i] = sum / MathMin(i + 1, per);
     }
  }

void AtrCalc(const MqlRates &r[], const int n, const int per, double &out[])
  {
   ArrayResize(out, n);
   if(n <= 0)
      return;
   out[0] = r[0].high - r[0].low;
   for(int i = 1; i < n; i++)
     {
      double tr = MathMax(r[i].high - r[i].low,
                          MathMax(MathAbs(r[i].high - r[i - 1].close), MathAbs(r[i].low - r[i - 1].close)));
      if(i < per)
         out[i] = (out[i - 1] * i + tr) / (i + 1);
      else
         out[i] = (out[i - 1] * (per - 1) + tr) / per;
     }
  }

void RsiCalc(const double &cl[], const int n, const int per, double &out[])
  {
   ArrayResize(out, n);
   double ag = 0, al = 0;
   for(int i = 0; i < n; i++)
     {
      if(i == 0)
        {
         out[i] = 50;
         continue;
        }
      double ch = cl[i] - cl[i - 1];
      double up = ch > 0 ? ch : 0, dn = ch < 0 ? -ch : 0;
      if(i <= per)
        {
         ag += up / per;
         al += dn / per;
         out[i] = 50;
         if(i < per)
            continue;
        }
      else
        {
         ag = (ag * (per - 1) + up) / per;
         al = (al * (per - 1) + dn) / per;
        }
      out[i] = (al <= 0) ? 100.0 : 100.0 - 100.0 / (1.0 + ag / al);
     }
  }

void MaCalc(const double &cl[], const int n, double &out[])
  {
   if(InpMaType == MM_SMA)
      Sma(cl, n, InpMaPeriod, out);
   else
      Ema(cl, n, InpMaPeriod, out);
  }

// charge les bougies M5 clôturées de la paire du graphique et recalcule les séries si une bougie s'est ajoutée
bool LoadM5(const datetime T)
  {
   // rien à recharger tant qu'aucune bougie M5 ne s'est clôturée (ou que l'heure du rejeu n'a pas changé)
   if(g_n > 0)
     {
      if(InpReplay && g_loadT == T)
         return true;
      if(!InpReplay && iTime(_Symbol, PERIOD_M5, 1) == g_keyT)
         return true;
     }
   int need = (int)MathMax(InpStatBars, InpDivBars + 100) + InpMaPeriod + 80;
   MqlRates r[];
   int n;
   if(!InpReplay)
      n = CopyRates(_Symbol, PERIOD_M5, 1, need, r);
   else
      n = CopyRates(_Symbol, PERIOD_M5, T - 300, need, r);
   if(n < InpMaPeriod + InpMacdSlow + 40)
      return false;
   if(n == g_n && r[n - 1].time == g_keyT)
      return true;
   g_loadT = T;
   ArrayResize(g_r, n);
   for(int i = 0; i < n; i++)
      g_r[i] = r[i];
   g_n = n;
   g_keyT = r[n - 1].time;
   double cl[];
   ArrayResize(cl, n);
   for(int i = 0; i < n; i++)
      cl[i] = g_r[i].close;
   MaCalc(cl, n, g_ma);
   AtrCalc(g_r, n, InpAtrPer, g_atr);
   double ef[], es[];
   Ema(cl, n, InpMacdFast, ef);
   Ema(cl, n, InpMacdSlow, es);
   ArrayResize(g_macd, n);
   for(int i = 0; i < n; i++)
      g_macd[i] = ef[i] - es[i];
   Ema(g_macd, n, InpMacdSig, g_sig);
   RsiCalc(cl, n, InpRsiPer, g_rsi);
   ArrayResize(g_roc, n);
   for(int i = 0; i < n; i++)
      g_roc[i] = (i >= InpRocPer && cl[i - InpRocPer] > 0) ? (cl[i] / cl[i - InpRocPer] - 1.0) * 100.0 : 0;
   return true;
  }

bool LvActive(const int j)
  {
   if(j <= 6)
      return true;
   if(j <= 8)
      return InpUsePrevHL;
   return InpUseOpens;
  }

// réunit pivots, haut/bas de la veille et ouvertures, triés du plus bas au plus haut
void BuildLevels()
  {
   g_Ln = 0;
   for(int j = 0; j < 12; j++)
     {
      if(!LvActive(j))
         continue;
      double v = (j < 7) ? g_lv[j] : g_xl[j - 7];
      if(v <= 0)
         continue;
      g_L[g_Ln] = v;
      g_LN[g_Ln] = LV9[j];
      g_LK[g_Ln] = j;
      g_Ln++;
     }
   for(int i = 1; i < g_Ln; i++)
     {
      double v = g_L[i];
      string nm = g_LN[i];
      int kd = g_LK[i];
      int k = i - 1;
      while(k >= 0 && g_L[k] > v)
        {
         g_L[k + 1] = g_L[k];
         g_LN[k + 1] = g_LN[k];
         g_LK[k + 1] = g_LK[k];
         k--;
        }
      g_L[k + 1] = v;
      g_LN[k + 1] = nm;
      g_LK[k + 1] = kd;
     }
  }

// pivots du jour et ADR (même définition du jour : bougie D1 du courtier)
bool CalcPivots(const datetime T)
  {
   g_pivOk = false;
   int sh = iBarShift(_Symbol, PERIOD_D1, T, false);
   if(sh < 0)
      return false;
   g_dayT = iTime(_Symbol, PERIOD_D1, sh);
   MqlRates d[];
   int n = CopyRates(_Symbol, PERIOD_D1, sh + 1, InpAdrDays + 12, d);
   if(n < 2 || g_dayT <= 0)
      return false;
   int pv = -1;
   for(int i = n - 1; i >= 0; i--)
     {
      int w = Dow(d[i].time);
      if(w >= 1 && w <= 5)
        {
         pv = i;
         break;
        }
     }
   if(pv < 0)
      return false;
   double H = d[pv].high, B = d[pv].low, C = d[pv].close;
   double P = (H + B + C) / 3.0;
   g_lv[3] = P;
   g_lv[4] = 2 * P - B;
   g_lv[2] = 2 * P - H;
   g_lv[5] = P + (H - B);
   g_lv[1] = P - (H - B);
   g_lv[6] = H + 2 * (P - B);
   g_lv[0] = B - 2 * (H - P);
   g_prevDayT = d[pv].time;
   // niveaux en plus : haut et bas de la veille, ouvertures du jour, de la semaine et du mois
   g_xl[0] = H;
   g_xt[0] = g_dayT;
   g_xl[1] = B;
   g_xt[1] = g_dayT;
   g_xl[2] = iOpen(_Symbol, PERIOD_D1, sh);
   g_xt[2] = g_dayT;
   int shw = iBarShift(_Symbol, PERIOD_W1, T, false);
   int shm = iBarShift(_Symbol, PERIOD_MN1, T, false);
   g_xl[3] = (shw >= 0) ? iOpen(_Symbol, PERIOD_W1, shw) : 0;
   g_xt[3] = (shw >= 0) ? iTime(_Symbol, PERIOD_W1, shw) : g_dayT;
   g_xl[4] = (shm >= 0) ? iOpen(_Symbol, PERIOD_MN1, shm) : 0;
   g_xt[4] = (shm >= 0) ? iTime(_Symbol, PERIOD_MN1, shm) : g_dayT;
   BuildLevels();
   double sum = 0;
   int cnt = 0;
   for(int i = n - 1; i >= 0 && cnt < InpAdrDays; i--)
     {
      int w = Dow(d[i].time);
      if(w < 1 || w > 5)
         continue;
      sum += d[i].high - d[i].low;
      cnt++;
     }
   g_adr = (cnt > 0) ? sum / cnt : 0;
   g_adrN = cnt;
   g_pivOk = true;
   return true;
  }

// sommet (sens > 0) ou creux (sens < 0) fractal à la bougie i
bool IsFractal(const int i, const int side)
  {
   int f = InpFractal;
   if(i - f < 0 || i + f > g_n - 1)
      return false;
   for(int k = 1; k <= f; k++)
     {
      if(side > 0)
        {
         if(!(g_r[i].high > g_r[i - k].high) || !(g_r[i].high >= g_r[i + k].high))
            return false;
        }
      else
        {
         if(!(g_r[i].low < g_r[i - k].low) || !(g_r[i].low <= g_r[i + k].low))
            return false;
        }
     }
   return true;
  }

// divergence : achat = sommet du prix plus haut, oscillateur égal ou plus bas ; vente en miroir sur les creux
bool Diverge(const double &osc[], const int side)
  {
   if(!InpUseDiv)
      return false;
   int L = g_n - 1;
   int start = (int)MathMax(InpFractal, L - InpDivBars);
   int B = -1, A = -1;
   for(int i = L - InpFractal; i >= start; i--)
     {
      if(!IsFractal(i, side))
         continue;
      if(B < 0)
         B = i;
      else
        {
         A = i;
         break;
        }
     }
   if(A < 0 || B < 0 || L - B > InpDivRecent)
      return false;
   double tol = MathAbs(osc[A]) * InpDivTolPct / 100.0;
   if(side > 0)
      return (g_r[B].high > g_r[A].high && osc[B] <= osc[A] + tol);
   return (g_r[B].low < g_r[A].low && osc[B] >= osc[A] - tol);
  }

void CalcFuel()
  {
   int L = g_n - 1;
   int d = g_dir;
   // MACD
   double gap = d * (g_macd[L] - g_sig[L]);
   double slope = d * (g_macd[L] - g_macd[L - 1]);
   bool dv = Diverge(g_macd, d);
   if(gap < 0)
     {
      g_sMacd = -1;
      g_tMacd = "croisé contre le sens";
     }
   else if(dv)
     {
      g_sMacd = -1;
      g_tMacd = "divergence";
     }
   else if(gap > 0 && slope > 0)
     {
      g_sMacd = 1;
      g_tMacd = "bon côté du signal, pente dans le sens";
     }
   else
     {
      g_sMacd = 0;
      g_tMacd = "bon côté, pente qui faiblit";
     }
   // RSI
   double r = g_rsi[L];
   bool dr = Diverge(g_rsi, d);
   string rv = Num(r, 1);
   if(d > 0)
     {
      if(r > InpRsiHigh)       { g_sRsi = -1; g_tRsi = rv + " · surachat"; }
      else if(dr)              { g_sRsi = -1; g_tRsi = rv + " · divergence"; }
      else if(r >= InpRsiMid)  { g_sRsi = 1;  g_tRsi = rv + " · entre " + Num(InpRsiMid, 0) + " et " + Num(InpRsiHigh, 0); }
      else                     { g_sRsi = 0;  g_tRsi = rv + " · sous " + Num(InpRsiMid, 0); }
     }
   else
     {
      if(r < InpRsiLow)        { g_sRsi = -1; g_tRsi = rv + " · survente"; }
      else if(dr)              { g_sRsi = -1; g_tRsi = rv + " · divergence"; }
      else if(r <= InpRsiMid)  { g_sRsi = 1;  g_tRsi = rv + " · entre " + Num(InpRsiLow, 0) + " et " + Num(InpRsiMid, 0); }
      else                     { g_sRsi = 0;  g_tRsi = rv + " · au-dessus de " + Num(InpRsiMid, 0); }
     }
   // ROC
   double rc = d * g_roc[L], acc = d * (g_roc[L] - g_roc[L - 1]);
   bool dc = Diverge(g_roc, d);
   if(rc < 0)        { g_sRoc = -1; g_tRoc = "contre le sens (" + SNum(g_roc[L], 3) + " %)"; }
   else if(dc)       { g_sRoc = -1; g_tRoc = "divergence (sommet égal ou plus bas)"; }
   else if(acc > 0)  { g_sRoc = 1;  g_tRoc = "dans le sens, accélère"; }
   else              { g_sRoc = 0;  g_tRoc = "dans le sens, ralentit"; }
   g_score = g_sMacd + g_sRsi + g_sRoc;
  }

// dernière cassure d'un niveau dans le sens du trade (clôture M5 qui franchit le niveau)
void CalcRetest()
  {
   g_rtState = 0;
   g_rtLvl = -1;
   int L = g_n - 1;
   int kmin = (int)MathMax(1, L - InpRetestBars + 1);
   for(int k = L; k >= kmin && g_rtLvl < 0; k--)
     {
      if(g_r[k].time < g_dayT)
         break;
      if(g_dir > 0)
        {
         for(int j = g_Ln - 1; j >= 0; j--)
            if(g_r[k - 1].close <= g_L[j] && g_r[k].close > g_L[j])
              {
               g_rtLvl = j;
               g_rtTime = g_r[k].time;
               break;
              }
        }
      else
        {
         for(int j = 0; j < g_Ln; j++)
            if(g_r[k - 1].close >= g_L[j] && g_r[k].close < g_L[j])
              {
               g_rtLvl = j;
               g_rtTime = g_r[k].time;
               break;
              }
        }
     }
   if(g_rtLvl < 0)
      return;
   g_rtClose = g_r[L].close;
   bool held = (g_dir > 0) ? (g_rtClose > g_L[g_rtLvl]) : (g_rtClose < g_L[g_rtLvl]);
   g_rtState = held ? 1 : 2;
  }

// fréquence de correction observée sur l'historique M5 de la paire, pour un écart comparable
void CalcStats()
  {
   // l'étude ne se refait que si une bougie s'est ajoutée, si le sens change ou si l'écart a bougé
   if(g_stKeyT == g_keyT && g_stKeyDir == g_dir && MathAbs(g_stKeyD - g_d5) < 0.05)
      return;
   g_stKeyT = g_keyT;
   g_stKeyDir = g_dir;
   g_stKeyD = g_d5;
   g_stN = 0;
   g_stK = 0;
   if(g_d5 < InpStretch1)          // près de la MM : une « correction » n'a pas de sens
      return;
   int L = g_n - 1;
   int start = (int)MathMax(InpMaPeriod + InpAtrPer, L - InpStatBars);
   for(int i = start; i <= L - InpCorrBars; i++)
     {
      double a = g_atr[i];
      if(a <= 0)
         continue;
      double gap = g_r[i].close - g_ma[i];
      double di = g_dir * gap / a;
      if(di <= 0 || MathAbs(di - g_d5) > InpBucket)
         continue;
      g_stN++;
      double target = g_r[i].close - InpCorrFrac * gap;
      for(int k = i + 1; k <= i + InpCorrBars; k++)
        {
         if((g_dir > 0 && g_r[k].low <= target) || (g_dir < 0 && g_r[k].high >= target))
           {
            g_stK++;
            break;
           }
        }
     }
  }

void CalcStretch(const datetime T)
  {
   int L = g_n - 1;
   double pip = Pip();
   g_ma5 = g_ma[L];
   g_gap5 = (g_price - g_ma5) / pip;
   g_d5 = (g_atr[L] > 0) ? g_dir * (g_price - g_ma5) / g_atr[L] : 0;
   // MM et ATR M15 : recalculées seulement à la clôture d'une nouvelle bougie M15
   datetime k15 = InpReplay ? T : iTime(_Symbol, PERIOD_M15, 1);
   if(k15 != g_m15Key || !g_m15Ok)
     {
      g_m15Ok = false;
      MqlRates q[];
      int n15;
      if(!InpReplay)
         n15 = CopyRates(_Symbol, PERIOD_M15, 1, InpMaPeriod * 4 + 60, q);
      else
         n15 = CopyRates(_Symbol, PERIOD_M15, T - 900, InpMaPeriod * 4 + 60, q);
      if(n15 > InpMaPeriod + 20)
        {
         double c15[], ma15[], atr15[];
         ArrayResize(c15, n15);
         for(int i = 0; i < n15; i++)
            c15[i] = q[i].close;
         MaCalc(c15, n15, ma15);
         AtrCalc(q, n15, InpAtrPer, atr15);
         g_ma15Last = ma15[n15 - 1];
         g_atr15Last = atr15[n15 - 1];
         g_m15Key = k15;
         g_m15Ok = true;
        }
     }
   if(g_m15Ok)
     {
      g_ma15 = g_ma15Last;
      g_gap15 = (g_price - g_ma15) / pip;
      g_d15 = (g_atr15Last > 0) ? g_dir * (g_price - g_ma15) / g_atr15Last : 0;
     }
   CalcStats();
  }

bool Analyze(const datetime T)
  {
   if(!LoadM5(T))
     {
      g_anaMsg = "Historique M5 de " + _Symbol + " insuffisant";
      return false;
     }
   if(!CalcPivots(T))
     {
      g_anaMsg = "Bougies D1 de " + _Symbol + " en chargement";
      return false;
     }
   int L = g_n - 1;
   g_price = g_r[L].close;
   if(!InpReplay)
     {
      double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
      if(bid > 0)
         g_price = bid;
     }
   // plus haut / plus bas du jour jusqu'à l'instant étudié
   g_dayHi = 0;
   g_dayLo = 0;
   if(!InpReplay)
     {
      g_dayHi = iHigh(_Symbol, PERIOD_D1, 0);
      g_dayLo = iLow(_Symbol, PERIOD_D1, 0);
     }
   if(InpReplay || g_dayHi <= 0 || g_dayLo <= 0)
     {
      g_dayHi = g_price;
      g_dayLo = g_price;
      for(int i = L; i >= 0 && g_r[i].time >= g_dayT; i--)
        {
         g_dayHi = MathMax(g_dayHi, g_r[i].high);
         g_dayLo = MathMin(g_dayLo, g_r[i].low);
        }
     }
   g_dayHi = MathMax(g_dayHi, g_price);
   g_dayLo = MathMin(g_dayLo, g_price);
   // ADR : consommé, marge dans le sens
   g_adrPct = (g_adr > 0) ? (g_dayHi - g_dayLo) / g_adr * 100.0 : 0;
   if(g_dir > 0)
      g_margin = MathMax(0, g_dayLo + g_adr - g_price);
   else
      g_margin = MathMax(0, g_price - (g_dayHi - g_adr));
   // prochain pivot dans le sens et pivot derrière
   g_next = -1;
   g_behind = -1;
   if(g_dir > 0)
     {
      for(int j = 0; j < g_Ln; j++)
         if(g_L[j] > g_price)
           {
            g_next = j;
            break;
           }
      for(int j = g_Ln - 1; j >= 0; j--)
         if(g_L[j] <= g_price)
           {
            g_behind = j;
            break;
           }
     }
   else
     {
      for(int j = g_Ln - 1; j >= 0; j--)
         if(g_L[j] < g_price)
           {
            g_next = j;
            break;
           }
      for(int j = 0; j < g_Ln; j++)
         if(g_L[j] >= g_price)
           {
            g_behind = j;
            break;
           }
     }
   g_distNext = (g_next >= 0) ? MathAbs(g_L[g_next] - g_price) : 0;
   g_inBudget = (g_next >= 0 && g_distNext <= g_margin);
   CalcFuel();
   CalcRetest();
   CalcStretch(T);
   return true;
  }

//==================================================================
//  CONTRAINTES DU GROUPE
//==================================================================
double PipOf(const string sym)
  {
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   return (dg == 3 || dg == 5) ? pt * 10.0 : pt;
  }

// niveaux d'une paire (pivots, veille, ouvertures), ADR et ATR M15 ; mis en cache par jour et par bougie M15
bool PairLevels(const int p, const datetime T)
  {
   string sym = g_p[p].sym;
   int sh = iBarShift(sym, PERIOD_D1, T, false);
   if(sh < 0)
      return false;
   datetime day = iTime(sym, PERIOD_D1, sh);
   if(day <= 0)
      return false;
   if(g_cDay[p] != day)
     {
      MqlRates d[];
      int n = CopyRates(sym, PERIOD_D1, sh + 1, InpAdrDays + 12, d);
      if(n < 2)
         return false;
      int pv = -1;
      for(int i = n - 1; i >= 0; i--)
        {
         int w = Dow(d[i].time);
         if(w >= 1 && w <= 5)
           {
            pv = i;
            break;
           }
        }
      if(pv < 0)
         return false;
      double H = d[pv].high, B = d[pv].low, C = d[pv].close;
      double P = (H + B + C) / 3.0;
      g_cLv[p][0] = B - 2 * (H - P);
      g_cLv[p][1] = P - (H - B);
      g_cLv[p][2] = 2 * P - H;
      g_cLv[p][3] = P;
      g_cLv[p][4] = 2 * P - B;
      g_cLv[p][5] = P + (H - B);
      g_cLv[p][6] = H + 2 * (P - B);
      g_cLv[p][7] = H;
      g_cLv[p][8] = B;
      g_cLv[p][9] = iOpen(sym, PERIOD_D1, sh);
      int shw = iBarShift(sym, PERIOD_W1, T, false);
      int shm = iBarShift(sym, PERIOD_MN1, T, false);
      g_cLv[p][10] = (shw >= 0) ? iOpen(sym, PERIOD_W1, shw) : 0;
      g_cLv[p][11] = (shm >= 0) ? iOpen(sym, PERIOD_MN1, shm) : 0;
      double sum = 0;
      int cnt = 0;
      for(int i = n - 1; i >= 0 && cnt < InpAdrDays; i--)
        {
         int w = Dow(d[i].time);
         if(w < 1 || w > 5)
            continue;
         sum += d[i].high - d[i].low;
         cnt++;
        }
      g_cAdr[p] = (cnt > 0) ? sum / cnt : 0;
      g_cDay[p] = day;
     }
   datetime k15 = InpReplay ? T : iTime(sym, PERIOD_M15, 1);
   if(g_cM15[p] != k15 || g_cAtr15[p] <= 0)
     {
      MqlRates q[];
      int n15;
      if(InpReplay)
         n15 = CopyRates(sym, PERIOD_M15, T - 900, InpAtrPer * 3 + 5, q);
      else
         n15 = CopyRates(sym, PERIOD_M15, 1, InpAtrPer * 3 + 5, q);
      if(n15 > InpAtrPer + 1)
        {
         double a[];
         AtrCalc(q, n15, InpAtrPer, a);
         g_cAtr15[p] = a[n15 - 1];
         g_cM15[p] = k15;
        }
     }
   return (g_cAtr15[p] > 0 && g_cAdr[p] > 0);
  }

// plus haut / plus bas du jour d'une paire jusqu'à l'instant étudié
void PairDayHL(const int p, const datetime T, const double px, double &hi, double &lo)
  {
   string sym = g_p[p].sym;
   hi = px;
   lo = px;
   if(!InpReplay)
     {
      double h = iHigh(sym, PERIOD_D1, 0), l = iLow(sym, PERIOD_D1, 0);
      if(h > 0)
         hi = MathMax(hi, h);
      if(l > 0)
         lo = MathMin(lo, l);
      return;
     }
   MqlRates m[];
   int n = CopyRates(sym, PERIOD_M5, g_cDay[p], T - 300, m);
   for(int i = 0; i < n; i++)
     {
      hi = MathMax(hi, m[i].high);
      lo = MathMin(lo, m[i].low);
     }
  }

// pour la forte et la faible : 7 paires, prochain niveau dans le sens, place, ADR, état
void CalcGroups(const datetime T)
  {
   g_grOk = false;
   g_grAll = false;
   if(!InpShowGroups || !g_duelReady)
      return;
   if(g_inGrid >= 0 && g_strong >= 0)
     {
      g_gCcy[0] = g_strong;
      g_gCcy[1] = g_weak;
     }
   else
     {
      g_gCcy[0] = g_order[0];
      g_gCcy[1] = g_order[7];
     }
   g_gSide[0] = 1;
   g_gSide[1] = -1;
   bool all = true;
   for(int g = 0; g < 2; g++)
     {
      int C = g_gCcy[g], s = g_gSide[g], k = 0;
      g_gFree[g] = 0;
      g_gWall[g] = 0;
      g_gOut[g] = 0;
      g_gLost[g] = 0;
      g_gBest[g] = -1;
      double bestRoom = -1;
      for(int O = 0; O < 8; O++)
        {
         if(O == C)
            continue;
         int p = g_pi[C][O];
         GroupRow r;
         r.p = p;
         r.dir = (g_p[p].b == C) ? s : -s;
         r.lvl = -1;
         r.dist = 0;
         r.distAtr = 0;
         r.adrPct = 0;
         r.margin = 0;
         r.state = -1;
         bool fr = true;
         double px = PairPrice(p, T, fr);
         if(px > 0 && PairLevels(p, T))
           {
            double pip = PipOf(g_p[p].sym), atr = g_cAtr15[p], adr = g_cAdr[p];
            double hi = px, lo = px;
            PairDayHL(p, T, px, hi, lo);
            double best = 0;
            for(int j = 0; j < 12; j++)
              {
               if(!LvActive(j) || g_cLv[p][j] <= 0)
                  continue;
               double lv = g_cLv[p][j];
               if(r.dir > 0 && lv > px && (r.lvl < 0 || lv < best))
                 {
                  r.lvl = j;
                  best = lv;
                 }
               if(r.dir < 0 && lv < px && (r.lvl < 0 || lv > best))
                 {
                  r.lvl = j;
                  best = lv;
                 }
              }
            double mPx = (r.dir > 0) ? MathMax(0, lo + adr - px) : MathMax(0, px - (hi - adr));
            r.margin = mPx / pip;
            r.adrPct = (hi - lo) / adr * 100.0;
            if(r.lvl >= 0)
              {
               r.dist = MathAbs(best - px) / pip;
               r.distAtr = MathAbs(best - px) / atr;
              }
            double pctC = (g_p[p].b == C) ? g_pct[p] : -g_pct[p];
            if(pctC * s <= 0)
              {
               r.state = 3;
               g_gLost[g]++;
              }
            else if(r.lvl >= 0 && r.distAtr < InpWallAtr)
              {
               r.state = 1;
               g_gWall[g]++;
              }
            else if((r.lvl >= 0 && MathAbs(best - px) > mPx) || r.adrPct >= InpAdrFull)
              {
               r.state = 2;
               g_gOut[g]++;
              }
            else
              {
               r.state = 0;
               g_gFree[g]++;
               double room = (r.lvl >= 0) ? r.distAtr : mPx / atr;
               if(room > bestRoom)
                 {
                  bestRoom = room;
                  g_gBest[g] = p;
                 }
              }
           }
         else
            all = false;
         g_gr[g][k] = r;
         k++;
        }
     }
   g_grOk = true;
   g_grAll = all;
  }

//==================================================================
//  SÉANCES
//==================================================================
double BeninHourF(const datetime T)
  {
   MqlDateTime d;
   TimeToStruct(ServerToBenin(T), d);
   return d.hour + d.min / 60.0;
  }

int MinTo(const double openH, const double h)
  {
   double d = openH - h;
   if(d < 0)
      d += 24;
   return (int)MathRound(d * 60);
  }

int MinSince(const double openH, const double h)
  {
   double d = h - openH;
   if(d < 0)
      d += 24;
   return (int)MathRound(d * 60);
  }

string SessionName(const double h)
  {
   if(h >= 22.5 || h < InpTokyoOpen)
      return "rollover";
   if(h < InpLondonOpen)
      return "Tokyo";
   if(h < InpNyOpen)
      return (h >= 12 && h < 13.5) ? "Londres, creux de midi" : "Londres";
   if(h < 18)
      return "Londres + New York";
   if(h < 20)
      return "New York";
   return "fin de New York";
  }

// une grande ouverture approche ou vient de se faire
string SessionRisk(const double h)
  {
   int tl = MinTo(InpLondonOpen, h), sl = MinSince(InpLondonOpen, h);
   int tn = MinTo(InpNyOpen, h), sn = MinSince(InpNyOpen, h);
   if(sl < InpSessWarn)
      return "Londres vient d'ouvrir (" + IntegerToString(sl) + " min)";
   if(tl <= InpSessWarn)
      return "ouverture de Londres dans " + IntegerToString(tl) + " min";
   if(sn < InpSessWarn)
      return "New York vient d'ouvrir (" + IntegerToString(sn) + " min)";
   if(tn <= InpSessWarn)
      return "ouverture de New York dans " + IntegerToString(tn) + " min";
   return "";
  }

//==================================================================
//  SCÉNARIOS
//==================================================================
void ScInit(const int i, const string key, const string name, const color col)
  {
   g_sc[i].key = key;
   g_sc[i].name = name;
   g_sc[i].col = col;
   g_sc[i].ok = 0;
   g_sc[i].tot = 0;
   g_sc[i].pro = "";
   g_sc[i].con = "";
   g_sc[i].l1 = "";
   g_sc[i].l2 = "";
  }

// un critère : ce qui le soutient (oui) ou ce qui manque (non)
void Crit(const int i, const bool met, const string yes, const string no)
  {
   g_sc[i].tot++;
   if(met)
     {
      g_sc[i].ok++;
      g_sc[i].pro = g_sc[i].pro + (g_sc[i].pro == "" ? "" : ", ") + yes;
     }
   else
      g_sc[i].con = g_sc[i].con + (g_sc[i].con == "" ? "" : ", ") + no;
  }

void BuildScenarios(const datetime T)
  {
   g_scN = 0;
   double h = BeninHourF(T);
   g_sess = SessionName(h);
   g_sessRisk = SessionRisk(h);
   if(!g_duelReady || !g_anaOk || g_inGrid < 0 || g_n < 10)
      return;
   int L = g_n - 1;
   double atr15 = (g_m15Ok && g_atr15Last > 0) ? g_atr15Last : g_atr[L] * 2.0;
   if(atr15 <= 0)
      atr15 = Pip();
   bool held = g_duelHeld;
   bool broken = (g_wins[g_strong] <= 4 || g_wins[g_weak] >= 3);
   bool fuelGo = (g_score >= InpScoreGo), fuelBad = (g_score <= InpScoreExit);
   bool vStretch = (g_d5 >= InpStretch2), stretch = (g_d5 >= InpStretch1);
   bool hasNext = (g_next >= 0);
   double nextAtr = hasNext ? g_distNext / atr15 : 99;
   bool wall = hasNext && nextAtr < InpWallAtr;
   bool room = hasNext ? (g_inBudget && !wall) : (g_margin > 0);
   bool adrHigh = (g_adrPct >= InpAdrOk);
   bool fake = (g_rtState == 2);
   bool risk = (g_sessRisk != "");
   int gw = g_grOk ? g_gWall[0] + g_gWall[1] + g_gOut[0] + g_gOut[1] : 0;
   int gl = g_grOk ? g_gLost[0] + g_gLost[1] : 0;
   bool groupFree = g_grOk && g_gFree[0] >= 4 && g_gFree[1] >= 4;
   bool groupStuck = g_grOk && gw >= 6;
   // déclencheur : sommet (achat) ou creux (vente) des 30 dernières minutes
   double sw = (g_dir > 0) ? g_r[L].high : g_r[L].low;
   for(int i = L; i > L - 6 && i >= 0; i--)
      sw = (g_dir > 0) ? MathMax(sw, g_r[i].high) : MathMin(sw, g_r[i].low);
   string nxt = hasNext ? LvTxt(g_next) : "pas de niveau devant";
   string nxtS = hasNext ? g_LN[g_next] : "niveau";
   string bhd = (g_behind >= 0) ? LvTxt(g_behind) : "la MM" + IntegerToString(InpMaPeriod) + " M5 (" + Px(g_ma5) + ")";
   string over = (g_dir > 0) ? "au-dessus de" : "en dessous de";
   string under = (g_dir > 0) ? "sous" : "au-dessus de";

   // A. continuation
   ScInit(0, "A", "CONTINUATION", C_BULL);
   Crit(0, held, "duel tenu", "duel pas tenu");
   Crit(0, fuelGo, "carburant " + SNum(g_score, 0), "carburant seulement " + SNum(g_score, 0));
   Crit(0, room, hasNext ? nxtS + " dans le budget" : "marge ADR", wall ? nxtS + " au mur" : "pas assez de place (ADR)");
   Crit(0, !vStretch, "prix pas trop étiré", "très étiré (" + Num(g_d5, 1) + " ATR)");
   Crit(0, !fake, "pas de fausse cassure", "fausse cassure");
   Crit(0, groupFree, "groupes libres", "groupes contraints");
   Crit(0, !risk, "pas d'ouverture de séance proche", g_sessRisk);
   g_sc[0].l1 = "Entrée : clôture M3 " + over + " " + Px(sw) + ". Cible : " + nxt + ".";
   g_sc[0].l2 = "Invalidation : clôture M5 " + under + " " + bhd + ".";

   // B. repli puis reprise
   ScInit(1, "B", "REPLI PUIS REPRISE", C_WARN);
   Crit(1, held, "duel tenu", "duel pas tenu");
   Crit(1, stretch || !fuelGo, "prix étiré ou carburant moyen : un repli est probable", "ni étiré ni à court de carburant");
   Crit(1, !fake, "la cassure tient", "fausse cassure");
   Crit(1, !broken, "duel pas cassé", "duel en train de casser");
   Crit(1, g_behind >= 0, "un niveau derrière pour s'appuyer", "pas de niveau derrière");
   g_sc[1].l1 = "Attendre le repli vers " + bhd + (stretch ? " ou la MM" + IntegerToString(InpMaPeriod) + " M5 (" + Px(g_ma5) + ")" : "") +
                ", puis la reprise en M3.";
   g_sc[1].l2 = "Cible : " + nxt + ". Invalidation : clôture M5 franche " + under + " " + bhd + ".";

   // C. blocage
   ScInit(2, "C", "BLOCAGE", C_T2);
   Crit(2, wall, nxtS + " au mur (" + Num(nextAtr, 1) + " ATR)", "de la place devant");
   Crit(2, adrHigh, "ADR consommé à " + Num(g_adrPct, 0) + " %", "ADR encore disponible");
   Crit(2, groupStuck, "groupes contraints (" + IntegerToString(gw) + " paires au mur ou hors budget)", "groupes peu contraints");
   Crit(2, !fuelGo, "carburant moyen", "carburant fort");
   Crit(2, !held, "duel pas tenu", "duel tenu");
   g_sc[2].l1 = "Le prix devrait tourner entre " + bhd + " et " + nxt + ".";
   g_sc[2].l2 = "Pas de nouvelle entrée. Protéger une position déjà ouverte.";

   // D. retournement / sortie
   ScInit(3, "D", "RETOURNEMENT / SORTIE", C_BEAR);
   int back = -1;
   string fkTxt = "", rtTxt = Px(sw);
   if(fake && g_rtLvl >= 0)
     {
      back = g_rtLvl - g_dir;
      fkTxt = "fausse cassure de " + g_LN[g_rtLvl];
      rtTxt = LvTxt(g_rtLvl);
     }
   Crit(3, fake, fkTxt, "pas de fausse cassure");
   Crit(3, fuelBad, "carburant épuisé (" + SNum(g_score, 0) + ")", "carburant présent");
   Crit(3, broken, "duel qui casse (" + CCY[g_strong] + " " + IntegerToString(g_wins[g_strong]) + "/7, " + CCY[g_weak] + " " +
        IntegerToString(g_wins[g_weak]) + "/7)", "duel pas cassé");
   Crit(3, risk, g_sessRisk, "pas d'ouverture de séance proche");
   Crit(3, gl >= 3, "le groupe perd des duels (" + IntegerToString(gl) + ")", "le groupe gagne ses duels");
   g_sc[3].l1 = "Prendre les gains ou sortir" + (back >= 0 && back < g_Ln ? " : retour probable vers " + LvTxt(back) : "") +
                ". Jamais de trade contre le duel.";
   g_sc[3].l2 = "Ce scénario tombe si le prix repasse " + over + " " + rtTxt + ".";

   // classement : la part des critères réunis, puis l'ordre A, B, C, D
   g_scN = 4;
   for(int i = 0; i < 4; i++)
      g_scOrd[i] = i;
   for(int i = 0; i < 3; i++)
      for(int j = 0; j < 3 - i; j++)
        {
         int a = g_scOrd[j], b = g_scOrd[j + 1];
         double ra = (double)g_sc[a].ok / MathMax(1, g_sc[a].tot);
         double rb = (double)g_sc[b].ok / MathMax(1, g_sc[b].tot);
         if(rb > ra + 1e-9)
           {
            g_scOrd[j] = b;
            g_scOrd[j + 1] = a;
           }
        }
  }

//==================================================================
//  DÉCISION : les critères tirés de l'étude des 1×1 (18 jours, 468 cas)
//==================================================================
// rangs des 8 devises à chaque clôture M5 des 3 dernières heures (même jour du courtier)
void CalcRankHistory(const datetime T)
  {
   datetime tc = InpReplay ? T : iTime(_Symbol, PERIOD_M5, 1) + 300;
   if(tc <= 300)
      return;
   if(tc == g_rkKey && g_rkN > 0)
      return;
   int dsh = iBarShift(_Symbol, PERIOD_D1, tc - 1, false);
   datetime dayStart = (dsh >= 0) ? iTime(_Symbol, PERIOD_D1, dsh) : 0;
   double cl[28][RK_MAX];
   for(int p = 0; p < 28; p++)
     {
      if(!g_p[p].exists)
        {
         g_rkN = 0;
         return;
        }
      MqlRates r[];
      int n = CopyRates(g_p[p].sym, PERIOD_M5, tc - 300, RK_MAX + 5, r);
      if(n < 2)
        {
         g_rkN = 0;
         return;
        }
      int j = n - 1;
      for(int k = 0; k < RK_MAX; k++)
        {
         datetime bt = tc - 300 - (datetime)k * 300;      // ouverture de la bougie qui clôture à tc - k×5 min
         while(j > 0 && r[j].time > bt)
            j--;
         cl[p][k] = r[j].close;
        }
     }
   g_rkN = 0;
   for(int k = 0; k < RK_MAX; k++)
     {
      datetime tk = tc - (datetime)k * 300;
      if(tk - 300 < dayStart)                               // les rangs repartent à zéro chaque jour
         break;
      double pct[28];
      bool good = true;
      for(int p = 0; p < 28; p++)
        {
         double rf = PairRef(p, tk - 1);
         if(rf <= 0 || cl[p][k] <= 0)
           {
            good = false;
            break;
           }
         pct[p] = (cl[p][k] / rf - 1.0) * 100.0;
        }
      if(!good)
         break;
      int w[8], ord[8];
      double av[8];
      RankFrom(pct, w, av, ord);
      for(int q = 0; q < 8; q++)
         g_rkH[k][ord[q]] = q;
      g_rkN++;
     }
   g_rkKey = tc;
  }

// minutes passées sans interruption entre les rangs lo et hi (0 = n°1, 7 = n°8), 10 min de coupure tolérées
int AgeIn(const int c, const int lo, const int hi)
  {
   int age = 0, miss = 0;
   for(int k = 0; k < g_rkN; k++)
     {
      int rk = g_rkH[k][c];
      if(rk >= lo && rk <= hi)
        {
         age = (k + 1) * 5;
         miss = 0;
        }
      else
        {
         miss++;
         if(miss > 2)
            break;
        }
     }
   return age;
  }

// force (prix contre EMA50) et momentum (MACD) d'une unité de temps, sur la dernière bougie clôturée
bool AlignTF(const ENUM_TIMEFRAMES tf, const datetime T, int &f, int &m)
  {
   MqlRates r[];
   int n;
   if(InpReplay)
      n = CopyRates(_Symbol, tf, T - PeriodSeconds(tf), 160, r);
   else
      n = CopyRates(_Symbol, tf, 1, 160, r);
   if(n < 60)
      return false;
   double cl[], ema[], ef[], es[], mc[], sg[];
   ArrayResize(cl, n);
   for(int i = 0; i < n; i++)
      cl[i] = r[i].close;
   Ema(cl, n, 50, ema);
   Ema(cl, n, InpMacdFast, ef);
   Ema(cl, n, InpMacdSlow, es);
   ArrayResize(mc, n);
   for(int i = 0; i < n; i++)
      mc[i] = ef[i] - es[i];
   Ema(mc, n, InpMacdSig, sg);
   int L = n - 1;
   f = (cl[L] > ema[L]) ? 1 : (cl[L] < ema[L] ? -1 : 0);
   m = (mc[L] > 0 && mc[L] > sg[L]) ? 1 : ((mc[L] < 0 && mc[L] < sg[L]) ? -1 : 0);
   return true;
  }

void CalcAlign(const datetime T)
  {
   datetime key = InpReplay ? T : iTime(_Symbol, PERIOD_M5, 1);
   if(key != g_alKey || !g_alOk)
     {
      ENUM_TIMEFRAMES tfs[4] = {PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4};
      g_alOk = true;
      for(int i = 0; i < 4; i++)
        {
         int f = 0, m = 0;
         if(!AlignTF(tfs[i], T, f, m))
           {
            g_alOk = false;
            break;
           }
         g_alFv[i] = f;
         g_alMv[i] = m;
        }
      if(g_alOk)
         g_alKey = key;
     }
   g_alF = 0;
   g_alM = 0;
   if(!g_alOk)
      return;
   for(int i = 0; i < 4; i++)
     {
      if(g_alFv[i] == g_dir)
         g_alF++;
      if(g_alMv[i] == g_dir)
         g_alM++;
     }
  }

// heures « a-b » séparées par des virgules ; a-b = de a h à b h (b exclue), 22-3 passe minuit
bool InHours(const string spec, const int h)
  {
   string parts[];
   int n = StringSplit(spec, ',', parts);
   for(int i = 0; i < n; i++)
     {
      string ab[];
      if(StringSplit(parts[i], '-', ab) != 2)
         continue;
      int a = (int)StringToInteger(ab[0]), b = (int)StringToInteger(ab[1]);
      if(a <= b ? (h >= a && h < b) : (h >= a || h < b))
         return true;
     }
   return false;
  }

void AddCr(const bool ok, const string txt)
  {
   if(g_crN >= 8)
      return;
   g_crOk[g_crN] = ok;
   g_crTxt[g_crN] = txt;
   g_crN++;
  }

void BuildDecision(const datetime T)
  {
   g_crN = 0;
   g_crOkN = 0;
   g_decObj = "";
   if(!g_duelReady || !g_anaOk)
     {
      g_decTitle = "EN CHARGEMENT";
      g_decCol = C_T3;
      return;
     }
   if(g_inGrid < 0)
     {
      g_decTitle = "HORS GRILLE";
      g_decCol = C_T3;
      g_decObj = "La paire du graphique n'est ni 1×1, ni 1×2, ni 2×1 : pas d'entrée.";
      return;
     }
   MqlDateTime d;
   TimeToStruct(ServerToBenin(T), d);
   int h = d.hour;
   string hh = (h < 10 ? "0" : "") + IntegerToString(h) + "h";
   bool bad = InHours(InpBadHours, h), good = InHours(InpGoodHours, h);
   // 1. l'heure
   AddCr(good && !bad, "Heure " + hh + (bad ? " : turbulence de l'ouverture, pas d'entrée" : (good ? " : bonne fenêtre" : " : fenêtre moyenne")));
   // 2. la faible déjà installée en bas
   int lo = (g_inGrid == 1) ? 6 : 7;                       // en 1×2 la faible est n°7
   int wa = AgeIn(g_weak, lo, 7);
   string capW = (g_rkN > 0 && wa >= g_rkN * 5) ? "plus de " : "";
   AddCr(wa >= InpWeakAgeMin, CCY[g_weak] + (lo == 7 ? " n°8 depuis " : " dans les 2 dernières depuis ") + capW +
         IntegerToString(wa) + " min (il faut " + IntegerToString(InpWeakAgeMin) + ")");
   // 3. la forte déjà en haut il y a une heure
   int sr = (g_rkN > 12) ? g_rkH[12][g_strong] : -1;
   AddCr(sr >= 0 && sr <= 1, CCY[g_strong] + (sr < 0 ? " : historique d'1 h pas encore disponible" :
                                                   " n°" + IntegerToString(sr + 1) + " il y a 1 h" + (sr <= 1 ? "" : " (arrivée d'un saut)")));
   // 4. le duel
   AddCr(g_duelHeld, "Duel " + CCY[g_strong] + " " + IntegerToString(g_wins[g_strong]) + "/7, " + CCY[g_weak] + " " +
         IntegerToString(g_wins[g_weak]) + "/7" + (g_duelHeld ? " : tenu" : " : pas tenu (6/7 et 1/7)"));
   // 5. l'alignement 4 UT
   AddCr(g_alOk && g_alF == 4 && g_alM == 4, g_alOk ? "Alignement M5·M15·H1·H4 : force " + IntegerToString(g_alF) + "/4, momentum " +
         IntegerToString(g_alM) + "/4" : "Alignement 4 UT : données en chargement");
   // 6. pas étiré
   double rsi = (g_n > 0) ? g_rsi[g_n - 1] : 50;
   bool rsiOk = (g_dir > 0) ? (rsi <= InpRsiHigh) : (rsi >= InpRsiLow);
   bool notStr = (g_d5 < InpStretch2) && rsiOk;
   AddCr(notStr, "Étirement " + SNum(g_d5, 1) + " ATR, RSI " + Num(rsi, 0) + (notStr ? " : pas étiré" : " : étiré, attendre un repli"));
   // 7. la place jusqu'au prochain niveau
   double atr15 = (g_m15Ok && g_atr15Last > 0) ? g_atr15Last : 0;
   bool wall = (g_next >= 0 && atr15 > 0 && g_distNext / atr15 < InpWallAtr);
   bool room = (g_next >= 0) ? (g_inBudget && !wall) : (g_margin > 0);
   string rt;
   if(g_next < 0)
      rt = "Aucun niveau devant, marge ADR " + Num(g_margin / Pip(), 1) + " p";
   else
      rt = "Place jusqu'à " + g_LN[g_next] + " : " + Num(g_distNext / Pip(), 1) + " p" + (wall ? " (au mur)" : (g_inBudget ? " dans le budget ADR" : " hors budget ADR"));
   AddCr(room, rt);
   for(int i = 0; i < g_crN; i++)
      if(g_crOk[i])
         g_crOkN++;
   // verdict de la décision
   if(bad)
     {
      g_decTitle = "PAS D'ENTRÉE (horaire)";
      g_decCol = C_BEAR;
     }
   else if(g_crOkN == g_crN)
     {
      g_decTitle = "ENTRÉE POSSIBLE au signal M3";
      g_decCol = C_BULL;
     }
   else if(g_crOkN >= g_crN - 2)
     {
      g_decTitle = "PRESQUE : attendre";
      g_decCol = C_WARN;
     }
   else
     {
      g_decTitle = "PAS D'ENTRÉE";
      g_decCol = C_BEAR;
     }
   if(g_next >= 0)
      g_decObj = "Objectif : " + LvTxt(g_next) + ", à " + Num(g_distNext / Pip(), 1) +
                 " p. Sortir à l'objectif : attendre le changement de rang rend presque tout le gain.";
   else
      g_decObj = "Pas de niveau devant : viser la marge ADR (" + Num(g_margin / Pip(), 1) + " p) et protéger.";
  }

//==================================================================
//  ALERTES : un niveau touché ou cassé, la décision qui passe à 7/7
//==================================================================
// sens de la paire p dans la grille : +1 achat, -1 vente, 0 si elle n'y est pas
int GridDir(const int p, string &tag)
  {
   tag = "";
   if(!g_duelReady)
      return 0;
   for(int k = 0; k < 3; k++)
     {
      int pk = g_pi[g_gS[k]][g_gW[k]];
      if(pk == p)
        {
         tag = g_gName[k];
         return (g_p[p].b == g_gS[k]) ? 1 : -1;
        }
     }
   return 0;
  }

// le niveau suivant dans un sens donné, à partir d'un prix
int NextLevelOf(const int p, const double px, const int dir, double &v)
  {
   int best = -1;
   v = 0;
   for(int j = 0; j < 12; j++)
     {
      if(!LvActive(j) || g_cLv[p][j] <= 0)
         continue;
      double lv = g_cLv[p][j];
      if(dir > 0 && lv > px && (best < 0 || lv < v))
        {
         best = j;
         v = lv;
        }
      if(dir < 0 && lv < px && (best < 0 || lv > v))
        {
         best = j;
         v = lv;
        }
     }
   return best;
  }

void PushAlert(const string msg)
  {
   for(int i = AL_LOG - 1; i > 0; i--)
      g_alLog[i] = g_alLog[i - 1];
   g_alLog[0] = TimeToString(ServerToBenin(TimeTradeServer()), TIME_MINUTES) + "  " + msg;
   if(g_alLogN < AL_LOG)
      g_alLogN++;
   if(InpAlertPopup)
      Alert("Pivots · ", msg);
  }

// flèche sur le graphique quand la paire du graphique casse un niveau
void MarkBreak(const datetime t, const double v, const int side, const int j)
  {
   string n = PFXL + "brk_" + IntegerToString((long)t) + "_" + IntegerToString(j);
   if(ObjectFind(0, n) >= 0)
      return;
   ObjectCreate(0, n, side > 0 ? OBJ_ARROW_UP : OBJ_ARROW_DOWN, 0, t, v);
   ObjectSetInteger(0, n, OBJPROP_COLOR, side > 0 ? C_BULL : C_BEAR);
   ObjectSetInteger(0, n, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, side > 0 ? ANCHOR_TOP : ANCHOR_BOTTOM);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
  }

void CheckPairAlerts(const int p, const datetime T)
  {
   if(p < 0 || !g_p[p].exists || !PairLevels(p, T))
      return;
   string sym = g_p[p].sym;
   double pip = PipOf(sym);
   double bid = SymbolInfoDouble(sym, SYMBOL_BID);
   if(bid <= 0)
      return;
   string tag = "";
   int gd = GridDir(p, tag);
   string ctx = (gd != 0) ? " · " + tag + " " + (gd > 0 ? "achat" : "vente") : (p == g_cp ? " · paire hors grille" : "");
   // nouveau jour du courtier : on réarme tout
   if(g_alDay[p] != g_cDay[p])
     {
      g_alDay[p] = g_cDay[p];
      for(int j = 0; j < 12; j++)
        {
         g_alArmed[p][j] = false;
         g_alBroke[p][j] = 0;
        }
      g_alBarT[p] = 0;
      g_alInit[p] = false;
     }
   // 1. cassure : la dernière bougie M5 clôture de l'autre côté du niveau
   datetime bt = iTime(sym, PERIOD_M5, 1);
   if(InpAlertBreak && bt > 0 && bt != g_alBarT[p])
     {
      double c1 = iClose(sym, PERIOD_M5, 1), c2 = iClose(sym, PERIOD_M5, 2);
      if(g_alBarT[p] != 0 && c1 > 0 && c2 > 0 && bt >= g_cDay[p])
        {
         for(int j = 0; j < 12; j++)
           {
            if(!LvActive(j) || g_cLv[p][j] <= 0)
               continue;
            double lv = g_cLv[p][j];
            int side = 0;
            if(c2 <= lv && c1 > lv)
               side = 1;
            if(c2 >= lv && c1 < lv)
               side = -1;
            if(side == 0 || g_alBroke[p][j] == side)
               continue;
            g_alBroke[p][j] = side;
            double nv;
            int nj = NextLevelOf(p, c1, side, nv);
            string sens = (gd == 0) ? "" : (gd == side ? " · dans le sens du duel" : " · CONTRE le duel");
            string nxt = (nj >= 0) ? " · prochain : " + LV9[nj] + " à " + Num(MathAbs(nv - c1) / pip, 1) + " p" : "";
            PushAlert(g_p[p].name + " casse " + LV9[j] + (side > 0 ? " à la hausse" : " à la baisse") + " (clôture M5 " +
                      DoubleToString(c1, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) + ")" + sens + nxt + ctx);
            if(p == g_cp)
               MarkBreak(bt, lv, side, j);
           }
        }
      g_alBarT[p] = bt;
     }
   // 2. touche : le prix arrive à moins de InpTouchPips du niveau (réarmé quand il s'en éloigne)
   if(InpAlertTouch)
     {
      double tz = InpTouchPips * pip;
      for(int j = 0; j < 12; j++)
        {
         if(!LvActive(j) || g_cLv[p][j] <= 0)
            continue;
         double lv = g_cLv[p][j], dist = MathAbs(bid - lv);
         if(!g_alInit[p])
           {
            g_alArmed[p][j] = (dist > tz);          // au lancement, pas d'alerte sur un niveau où l'on est déjà
            continue;
           }
         if(dist > 3 * tz)
            g_alArmed[p][j] = true;
         else if(dist <= tz && g_alArmed[p][j])
           {
            g_alArmed[p][j] = false;
            PushAlert(g_p[p].name + " touche " + LV9[j] + " (" + DoubleToString(lv, (int)SymbolInfoInteger(sym, SYMBOL_DIGITS)) + ")" + ctx);
           }
        }
      g_alInit[p] = true;
     }
  }

void CheckAlerts(const datetime T)
  {
   if(!InpAlertOn || InpReplay || !g_duelReady)
      return;
   int done[4];
   int nd = 0;
   if(g_cp >= 0)
     {
      CheckPairAlerts(g_cp, T);
      done[nd++] = g_cp;
     }
   if(InpAlertScope == AL_GRID)
      for(int k = 0; k < 3; k++)
        {
         int pk = g_pi[g_gS[k]][g_gW[k]];
         bool seen = false;
         for(int i = 0; i < nd; i++)
            if(done[i] == pk)
               seen = true;
         if(seen)
            continue;
         CheckPairAlerts(pk, T);
         if(nd < 4)
            done[nd++] = pk;
        }
   // 3. la décision passe à 7/7 sur la paire du graphique
   bool full = (g_crN > 0 && g_crOkN == g_crN);
   if(InpAlertDecision && full && !g_alDecLast && g_cp >= 0)
      PushAlert(g_p[g_cp].name + " : " + IntegerToString(g_crOkN) + "/" + IntegerToString(g_crN) + " critères, " + g_decTitle + ". " + g_decObj);
   g_alDecLast = full;
  }

//==================================================================
//  RADAR D'ANCRAGE : n°1 contre n°8, 7, 6 · n°8 contre n°1, 2, 3
//==================================================================
// force (prix contre EMA50) et momentum (MACD) d'un symbole sur une unité de temps
bool AlignSym(const string sym, const ENUM_TIMEFRAMES tf, const datetime T, int &f, int &m)
  {
   MqlRates r[];
   int n;
   if(InpReplay)
      n = CopyRates(sym, tf, T - PeriodSeconds(tf), 160, r);
   else
      n = CopyRates(sym, tf, 1, 160, r);
   if(n < 60)
      return false;
   double cl[], ema[], ef[], es[], mc[], sg[];
   ArrayResize(cl, n);
   for(int i = 0; i < n; i++)
      cl[i] = r[i].close;
   Ema(cl, n, 50, ema);
   Ema(cl, n, InpMacdFast, ef);
   Ema(cl, n, InpMacdSlow, es);
   ArrayResize(mc, n);
   for(int i = 0; i < n; i++)
      mc[i] = ef[i] - es[i];
   Ema(mc, n, InpMacdSig, sg);
   int L = n - 1;
   f = (cl[L] > ema[L]) ? 1 : (cl[L] < ema[L] ? -1 : 0);
   m = (mc[L] > 0 && mc[L] > sg[L]) ? 1 : ((mc[L] < 0 && mc[L] < sg[L]) ? -1 : 0);
   return true;
  }

// alignement 4 UT d'une paire, mis en cache par bougie M5
bool PairAlign(const int p, const datetime T)
  {
   datetime key = InpReplay ? T : iTime(_Symbol, PERIOD_M5, 1);
   if(g_anAlKey[p] == key && key > 0)
      return true;
   ENUM_TIMEFRAMES tfs[4] = {PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4};
   for(int i = 0; i < 4; i++)
     {
      int f = 0, m = 0;
      if(!AlignSym(g_p[p].sym, tfs[i], T, f, m))
         return false;
      g_anFv[p][i] = f;
      g_anMv[p][i] = m;
     }
   g_anAlKey[p] = key;
   return true;
  }

// minutes depuis la dernière clôture M5 qui a cassé un niveau dans le sens (−1 = pas dans les 30 dernières minutes)
int RecentBreakCalc(const int p, const int dir, const datetime T, int &lvl)
  {
   lvl = -1;
   MqlRates r[];
   int n;
   if(InpReplay)
      n = CopyRates(g_p[p].sym, PERIOD_M5, T - 300, 7, r);
   else
      n = CopyRates(g_p[p].sym, PERIOD_M5, 1, 7, r);
   if(n < 2)
      return -1;
   for(int i = n - 1; i >= 1; i--)
     {
      if(r[i].time < g_cDay[p])
         break;
      for(int j = 0; j < 12; j++)
        {
         if(!LvActive(j) || g_cLv[p][j] <= 0)
            continue;
         double lv = g_cLv[p][j];
         if((dir > 0 && r[i - 1].close <= lv && r[i].close > lv) || (dir < 0 && r[i - 1].close >= lv && r[i].close < lv))
           {
            lvl = j;
            return (n - 1 - i) * 5;
           }
        }
     }
   return -1;
  }

int RecentBreak(const int p, const int dir, const datetime T, int &lvl)
  {
   // une cassure ne change qu'à la clôture d'une bougie M5 : on garde le résultat jusqu'à la suivante
   datetime key = InpReplay ? T : iTime(g_p[p].sym, PERIOD_M5, 1);
   int di = (dir > 0) ? 0 : 1;
   if(key > 0 && g_brKey[p][di] == key)
     {
      lvl = g_brLvl[p][di];
      return g_brMin[p][di];
     }
   int res = RecentBreakCalc(p, dir, T, lvl);
   g_brKey[p][di] = key;
   g_brLvl[p][di] = lvl;
   g_brMin[p][di] = res;
   return res;
  }

void AnInit(const int i, const string name, const int sR, const int wR)
  {
   g_an[i].name = name;
   g_an[i].sR = sR;
   g_an[i].wR = wR;
   g_an[i].ok = false;
   g_an[i].crOk = 0;
   g_an[i].miss = "";
  }

void AnCr(const int i, const bool ok, const string missTxt)
  {
   if(ok)
      g_an[i].crOk++;
   else
      g_an[i].miss += (g_an[i].miss == "" ? "" : ", ") + missTxt;
  }

void CalcAnchor(const datetime T)
  {
   g_anOk = false;
   g_anN = 0;
   if(!InpShowAnchor || !g_duelReady)
      return;
   AnInit(0, "1×8", 0, 7);
   AnInit(1, "1×7", 0, 6);
   AnInit(2, "1×6", 0, 5);
   AnInit(3, "2×8", 1, 7);
   AnInit(4, "3×8", 2, 7);
   g_anN = 5;
   MqlDateTime d;
   TimeToStruct(ServerToBenin(T), d);
   bool hourOk = InHours(InpGoodHours, d.hour) && !InHours(InpBadHours, d.hour);
   for(int i = 0; i < g_anN; i++)
     {
      AnchorRow a = g_an[i];
      a.S = g_order[a.sR];
      a.W = g_order[a.wR];
      a.p = g_pi[a.S][a.W];
      a.dir = (g_p[a.p].b == a.S) ? 1 : -1;
      bool fr = true;
      double px = PairPrice(a.p, T, fr);
      if(px <= 0 || !PairLevels(a.p, T))
        {
         g_an[i] = a;
         continue;
        }
      double pip = PipOf(g_p[a.p].sym), atr = g_cAtr15[a.p], adr = g_cAdr[a.p];
      double hi = px, lo = px;
      PairDayHL(a.p, T, px, hi, lo);
      // chemin déjà parcouru depuis l'ouverture du jour, dans le sens du duel
      double op = g_cLv[a.p][9];
      a.done = (op > 0 && adr > 0) ? a.dir * (px - op) / adr * 100.0 : 0;
      a.adrPct = (hi - lo) / adr * 100.0;
      // place jusqu'au prochain niveau
      double nv;
      a.lvl = NextLevelOf(a.p, px, a.dir, nv);
      a.dist = (a.lvl >= 0) ? MathAbs(nv - px) / pip : 0;
      a.distAtr = (a.lvl >= 0 && atr > 0) ? MathAbs(nv - px) / atr : 0;
      double mPx = (a.dir > 0) ? MathMax(0, lo + adr - px) : MathMax(0, px - (hi - adr));
      a.margin = mPx / pip;
      if(a.lvl >= 0 && a.distAtr < InpWallAtr)
         a.room = 1;
      else if((a.lvl >= 0 && MathAbs(nv - px) > mPx) || a.adrPct >= InpAdrFull)
         a.room = 2;
      else
         a.room = 0;
      // alignement 4 UT
      a.alOk = PairAlign(a.p, T);
      a.f = 0;
      a.m = 0;
      if(a.alOk)
         for(int k = 0; k < 4; k++)
           {
            if(g_anFv[a.p][k] == a.dir)
               a.f++;
            if(g_anMv[a.p][k] == a.dir)
               a.m++;
           }
      // âge des rangs
      a.wAge = AgeIn(a.W, a.wR, 7);
      a.sAgo = (g_rkN > 12) ? g_rkH[12][a.S] : -1;
      a.brk = RecentBreak(a.p, a.dir, T, a.brkLvl);
      a.ok = true;
      g_an[i] = a;
      // les 7 critères
      AnCr(i, hourOk, "heure");
      AnCr(i, a.wAge >= InpWeakAgeMin, CCY[a.W] + " installée " + IntegerToString(a.wAge) + " min");
      AnCr(i, a.sAgo >= 0 && a.sAgo <= MathMax(1, a.sR), CCY[a.S] + (a.sAgo < 0 ? " : 1 h d'historique manquante" : " n°" + IntegerToString(a.sAgo + 1) + " il y a 1 h"));
      double pctS = a.dir * g_pct[a.p];
      AnCr(i, g_wins[a.S] >= 5 && g_wins[a.W] <= 2 && pctS > 0, "duel");
      AnCr(i, a.alOk && a.f == 4 && a.m == 4, "alignement " + IntegerToString(a.f) + "/" + IntegerToString(a.m));
      AnCr(i, a.done < InpAncMaxDone, "déjà " + Num(a.done, 0) + " % de l'ADR");
      AnCr(i, a.room == 0, a.room == 1 ? "au mur" : "hors budget");
     }
   // classement : critères remplis, puis le moins avancé
   for(int i = 0; i < g_anN; i++)
      g_anOrd[i] = i;
   for(int i = 0; i < g_anN - 1; i++)
      for(int j = i + 1; j < g_anN; j++)
        {
         AnchorRow A = g_an[g_anOrd[i]], B = g_an[g_anOrd[j]];
         bool swap = (!A.ok && B.ok) || (A.ok && B.ok && (B.crOk > A.crOk || (B.crOk == A.crOk && B.done < A.done)));
         if(swap)
           {
            int t = g_anOrd[i];
            g_anOrd[i] = g_anOrd[j];
            g_anOrd[j] = t;
           }
        }
   g_anOk = true;
  }

// alerte quand un candidat remplit les 7 critères
void CheckAnchorAlerts()
  {
   if(!InpAlertAnchor || !g_anOk || InpReplay)
      return;
   for(int i = 0; i < g_anN; i++)
     {
      AnchorRow a = g_an[i];
      bool full = a.ok && a.crOk == 7;
      if(full && !g_anFull[i])
         PushAlert("Radar " + a.name + " " + g_p[a.p].name + (a.dir > 0 ? " achat" : " vente") + " : 7/7 critères. " +
                   (a.lvl >= 0 ? "Objectif " + LV9[a.lvl] + " à " + Num(a.dist, 1) + " p" : "Pas de niveau devant") +
                   ". Attendre la cassure M3.");
      g_anFull[i] = full;
     }
  }

bool NoEntry(const datetime T)
  {
   if(InpNoEntryFrom == InpNoEntryTo)
      return false;
   MqlDateTime d;
   TimeToStruct(ServerToBenin(T), d);
   int h = d.hour;
   if(InpNoEntryFrom > InpNoEntryTo)
      return (h >= InpNoEntryFrom || h < InpNoEntryTo);
   return (h >= InpNoEntryFrom && h < InpNoEntryTo);
  }

string LvTxt(const int j)
  {
   if(j < 0 || j >= g_Ln)
      return "-";
   return g_LN[j] + " (" + Px(g_L[j]) + ")";
  }

void BuildVerdict(const datetime T)
  {
   g_vL1 = "";
   g_vL2 = "";
   g_vL3 = "";
   g_vL4 = "";
   g_vL5 = "";
   double pip = Pip();
   if(g_cp < 0)
     {
      g_vTitle = "HORS GRILLE";
      g_vCol = C_T3;
      g_vL1 = "La paire du graphique n'est pas l'une des 28 paires suivies.";
      return;
     }
   if(!g_duelReady)
     {
      g_vTitle = "CHARGEMENT";
      g_vCol = C_T3;
      g_vL1 = "Duel : " + IntegerToString(g_duelLoaded) + "/28 paires prêtes.";
      g_vL2 = "Si ça dure : ouvrir un graphique de chaque paire manquante.";
      return;
     }
   if(!g_anaOk)
     {
      g_vTitle = "CHARGEMENT";
      g_vCol = C_T3;
      g_vL1 = g_anaMsg + ".";
      return;
     }
   if(g_inGrid < 0)
     {
      g_vTitle = "HORS GRILLE";
      g_vCol = C_T3;
      g_vL1 = "Pas de signal : la paire n'est ni 1×1, ni 1×2, ni 2×1.";
      g_vL2 = "Grille : " + g_p[g_pi[g_gS[0]][g_gW[0]]].name + ", " + g_p[g_pi[g_gS[1]][g_gW[1]]].name + ", " +
              g_p[g_pi[g_gS[2]][g_gW[2]]].name + ".";
      return;
     }
   bool turn = false;
   if(g_rtState == 2)
     {
      int back = g_rtLvl - g_dir;
      g_vTitle = "RETOURNEMENT POSSIBLE";
      g_vCol = C_BEAR;
      g_vL1 = "Fausse cassure de " + g_LN[g_rtLvl] + (back >= 0 && back < g_Ln ? " : retour probable vers " + LvTxt(back) + "." : ".");
      g_vL2 = "Prendre les gains ou sortir. Aucun trade contre le duel.";
      turn = true;
     }
   else if(g_score <= InpScoreExit)
     {
      g_vTitle = "RETOURNEMENT POSSIBLE";
      g_vCol = C_BEAR;
      g_vL1 = "Carburant épuisé (score " + SNum(g_score, 0) + ").";
      g_vL2 = "Prendre les gains ou sortir. Aucun trade contre le duel.";
      turn = true;
     }
   else if(g_score >= InpScoreGo && g_next < 0)
     {
      g_vTitle = "CONTINUATION";
      g_vCol = C_BULL;
      g_vL1 = "Au-delà du dernier niveau : pas de cible.";
     }
   else if(g_score >= InpScoreGo && g_inBudget)
     {
      g_vTitle = "CONTINUATION";
      g_vCol = C_BULL;
      g_vL1 = "Cible : " + LvTxt(g_next) + ", à " + Num(g_distNext / pip, 1) + " p, dans le budget ADR.";
     }
   else if(g_score >= InpScoreGo)
     {
      double mid = g_price + g_dir * g_distNext / 2.0;
      g_vTitle = "CONTINUATION PARTIELLE";
      g_vCol = C_BULL;
      g_vL1 = "Cible : mi-distance " + Px(mid) + ".";
      g_vL2 = g_LN[g_next] + " hors budget : " + Num(g_distNext / pip, 1) + " p pour une marge de " + Num(g_margin / pip, 1) + " p.";
     }
   else
     {
      g_vTitle = "SÉCURISER";
      g_vCol = C_WARN;
      g_vL1 = (g_next >= 0) ? "Protéger les gains, ne pas viser " + LvTxt(g_next) + "." : "Protéger les gains.";
      int w = (g_rtState == 1) ? g_rtLvl : g_behind;
      if(w >= 0)
         g_vL2 = "Attendre le retest de " + LvTxt(w) + ".";
     }
   string sN = CCY[g_strong] + " " + IntegerToString(g_wins[g_strong]) + "/7";
   string wN = CCY[g_weak] + " " + IntegerToString(g_wins[g_weak]) + "/7";
   if(g_duelHeld)
      g_vL3 = "Duel tenu (" + sN + ", " + wN + ")" + (turn ? " : plutôt une correction qu'un renversement." : ".");
   else
      g_vL3 = "Duel pas tenu : " + sN + ", " + wN + " (il faut 6/7 et 1/7).";
   if(NoEntry(T))
      g_vL4 = "Pas de nouvelle entrée entre " + IntegerToString(InpNoEntryFrom) + "h et " +
              (InpNoEntryTo < 10 ? "0" : "") + IntegerToString(InpNoEntryTo) + "h.";
   if(g_sessRisk != "")
      g_vL4 = g_vL4 + (g_vL4 == "" ? "" : " ") + "Attention : " + g_sessRisk + ".";
   // contraintes du groupe pour la paire du graphique
   if(g_grOk)
     {
      string st = "";
      for(int k = 0; k < 7; k++)
        {
         if(g_gr[0][k].p != g_cp)
            continue;
         GroupRow r = g_gr[0][k];
         if(r.state == 1)
            st = "Paire au mur : " + LV9[r.lvl] + " à " + Num(r.dist, 1) + " p (" + Num(r.distAtr, 1) + " ATR). ";
         else if(r.state == 2)
            st = "Prochain niveau de la paire hors budget ADR. ";
        }
      g_vL5 = st + "Groupes : " + CCY[g_gCcy[0]] + " " + IntegerToString(g_gFree[0]) + "/7 libres, " +
              CCY[g_gCcy[1]] + " " + IntegerToString(g_gFree[1]) + "/7 libres.";
     }
  }

//==================================================================
//  LIGNES DES PIVOTS
//==================================================================
color KColor(const int kd)
  {
   if(kd < 3)
      return C_BULL;
   if(kd == 3)
      return C_T1;
   if(kd < 7)
      return C_BEAR;
   if(kd < 9)
      return C_T3;
   if(kd == 11)
      return C_WARN;
   return C_T2;
  }

void DrawLines()
  {
   if(!InpDrawPivots || !g_pivOk)
      return;
   for(int j = 0; j < 12; j++)
     {
      string n = PFXL + "k" + IntegerToString(j);
      string t = n + "_t";
      double v = (j < 7) ? g_lv[j] : g_xl[j - 7];
      if(!LvActive(j) || v <= 0)
        {
         ObjectDelete(0, n);
         ObjectDelete(0, t);
         continue;
        }
      datetime t0 = (j < 7) ? g_dayT : g_xt[j - 7];
      datetime t1 = g_dayT + 86400;
      color c = KColor(j);
      if(ObjectFind(0, n) < 0)
        {
         ObjectCreate(0, n, OBJ_TREND, 0, t0, v, t1, v);
         ObjectSetInteger(0, n, OBJPROP_RAY_RIGHT, false);
         ObjectSetInteger(0, n, OBJPROP_RAY_LEFT, false);
         ObjectSetInteger(0, n, OBJPROP_BACK, true);
         ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
        }
      ObjectMove(0, n, 0, t0, v);
      ObjectMove(0, n, 1, t1, v);
      ObjectSetInteger(0, n, OBJPROP_COLOR, c);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, (j == 10 || j == 11) ? 2 : 1);
      int stl = STYLE_DOT;
      if(j == 3 || j >= 9)
         stl = STYLE_SOLID;
      else if(j == 2 || j == 4)
         stl = STYLE_DASH;
      ObjectSetInteger(0, n, OBJPROP_STYLE, stl);
      if(ObjectFind(0, t) < 0)
        {
         ObjectCreate(0, t, OBJ_TEXT, 0, t0, v);
         ObjectSetInteger(0, t, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, t, OBJPROP_HIDDEN, true);
         ObjectSetInteger(0, t, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER);
        }
      ObjectMove(0, t, 0, (j >= 10 && t0 < g_dayT) ? g_dayT : t0, v);
      ObjectSetString(0, t, OBJPROP_TEXT, " " + LV9[j] + "  " + Px(v));
      ObjectSetString(0, t, OBJPROP_FONT, FONT_TXT);
      ObjectSetInteger(0, t, OBJPROP_FONTSIZE, 7);
      ObjectSetInteger(0, t, OBJPROP_COLOR, c);
     }
  }

//==================================================================
//  PANNEAU (objets natifs, déplaçable par l'en-tête)
//==================================================================
int S(const double px) { return (int)MathRound(px * g_k); }

int F(const double pt) { return (int)MathMax(5, MathRound(pt * (InpPanelScale + g_scaleAdj) / 100.0)); }

void ApplyScale()
  {
   long dpi = TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   g_k = (dpi > 0 ? dpi / 96.0 : 1.0) * MathMax(50, MathMin(200, InpPanelScale + g_scaleAdj)) / 100.0;
  }

int TW(const string txt, const string font, const int pt)
  {
   uint w = 0, h = 0;
   TextSetFont(font, -F(pt) * 10);
   TextGetSize(txt, w, h);
   return (int)MathCeil((double)w / g_k);
  }

string Fit(string txt, const string font, const int pt, const int maxW)
  {
   if(TW(txt, font, pt) <= maxW)
      return txt;
   while(StringLen(txt) > 4 && TW(txt + "...", font, pt) > maxW)
      txt = StringSubstr(txt, 0, StringLen(txt) - 2);
   return txt + "...";
  }

// Registre des objets du panneau : une table (accès direct) + une copie locale de chaque propriété.
// On ne demande jamais rien au graphique (ObjectGet / ObjectFind attendent que MT5 ait fini
// sa file d'attente : c'est ce qui faisait ramer). On n'envoie une propriété que si elle change.
#define OI_N 10      // XDIST, YDIST, XSIZE, YSIZE, BGCOLOR, COLOR, BORDER_COLOR, FONTSIZE, ANCHOR, STATE
#define OS_N 2       // TEXT, FONT
int Reg(const string n, const ENUM_OBJECT type)
  {
   int i;
   if(g_objMap.TryGetValue(n, i))
      return i;
   i = g_objN;
   g_objN++;
   ArrayResize(g_objName, g_objN, 256);
   ArrayResize(g_objRX, g_objN, 256);
   ArrayResize(g_objRY, g_objN, 256);
   ArrayResize(g_objUsed, g_objN, 256);
   ArrayResize(g_objHidden, g_objN, 256);
   ArrayResize(g_oI, g_objN * OI_N, 256 * OI_N);
   ArrayResize(g_oS, g_objN * OS_N, 256 * OS_N);
   g_objName[i] = n;
   g_objUsed[i] = false;
   g_objHidden[i] = false;
   for(int k = 0; k < OI_N; k++)
      g_oI[i * OI_N + k] = LONG_MIN;
   for(int k = 0; k < OS_N; k++)
      g_oS[i * OS_N + k] = "\n#\t";
   g_objMap.Add(n, i);
   if(FrontId() == OTHER_ID)               // objet neuf dessiné par-dessus l'autre panneau
      g_newBehind = true;
   if(ObjectFind(0, n) < 0)                 // une seule fois dans la vie de l'objet
      ObjectCreate(0, n, type, 0, 0, 0);
   Common(n);
   if(type == OBJ_RECTANGLE_LABEL)
     {
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
     }
   g_dirty = true;
   return i;
  }

void SI(const int i, const int slot, const ENUM_OBJECT_PROPERTY_INTEGER p, const long v)
  {
   int k = i * OI_N + slot;
   if(g_oI[k] != v)
     {
      ObjectSetInteger(0, g_objName[i], p, v);
      g_oI[k] = v;
      g_dirty = true;
     }
  }

void SS(const int i, const int slot, const ENUM_OBJECT_PROPERTY_STRING p, const string v)
  {
   int k = i * OS_N + slot;
   if(g_oS[k] != v)
     {
      ObjectSetString(0, g_objName[i], p, v);
      g_oS[k] = v;
      g_dirty = true;
     }
  }

void PlaceI(const int i, const int x, const int y)
  {
   g_objRX[i] = S(x);
   g_objRY[i] = S(y);
   g_objUsed[i] = true;
   SI(i, 0, OBJPROP_XDISTANCE, g_px + g_objRX[i]);
   SI(i, 1, OBJPROP_YDISTANCE, g_py + g_objRY[i]);
   if(g_objHidden[i])
     {
      ObjectSetInteger(0, g_objName[i], OBJPROP_TIMEFRAMES, OBJ_ALL_PERIODS);
      g_objHidden[i] = false;
      g_dirty = true;
     }
  }

// hauteur d'un rectangle déjà dessiné (fond du panneau, cadre du verdict)
void SetH(const string id, const int h)
  {
   int i;
   if(g_objMap.TryGetValue(PFX + id, i))
      SI(i, 3, OBJPROP_YSIZE, MathMax(1, h));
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
   int i = Reg(PFX + id, OBJ_RECTANGLE_LABEL);
   PlaceI(i, x, y);
   SI(i, 2, OBJPROP_XSIZE, MathMax(1, S(w)));
   SI(i, 3, OBJPROP_YSIZE, MathMax(1, S(h)));
   SI(i, 4, OBJPROP_BGCOLOR, bg);
   SI(i, 5, OBJPROP_COLOR, border);
  }

void TextOne(const string id, const int x, const int y, string txt, const color c, const string font,
          const int pt, const ENUM_ANCHOR_POINT anchor = ANCHOR_LEFT_UPPER)
  {
   int i = Reg(PFX + id, OBJ_LABEL);
   if(txt == "")
      txt = " ";
   PlaceI(i, x, y);
   SI(i, 8, OBJPROP_ANCHOR, anchor);
   SS(i, 0, OBJPROP_TEXT, txt);
   SS(i, 1, OBJPROP_FONT, font);
   SI(i, 7, OBJPROP_FONTSIZE, F(pt));
   SI(i, 5, OBJPROP_COLOR, c);
  }

// v1.15 : MT5 coupe le texte d'une étiquette au-delà de 63 caractères.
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
      return;
     }
   TextOne(id, x, y, txt, c, font, pt, anchor);
  }

void Btn(const string id, const int x, const int y, const int w, const int h, const string txt,
         const color bg, const color fg, const color border, const string font, const int pt)
  {
   int i = Reg(PFX + id, OBJ_BUTTON);
   PlaceI(i, x, y);
   SI(i, 2, OBJPROP_XSIZE, S(w));
   SI(i, 3, OBJPROP_YSIZE, S(h));
   SS(i, 0, OBJPROP_TEXT, txt);
   SS(i, 1, OBJPROP_FONT, font);
   SI(i, 7, OBJPROP_FONTSIZE, F(pt));
   SI(i, 4, OBJPROP_BGCOLOR, bg);
   SI(i, 5, OBJPROP_COLOR, fg);
   SI(i, 6, OBJPROP_BORDER_COLOR, border);
   SI(i, 9, OBJPROP_STATE, 0);
  }

void BeginPass()
  {
   for(int i = 0; i < g_objN; i++)
      g_objUsed[i] = false;
  }

void EndPass()
  {
   for(int i = 0; i < g_objN; i++)
      if(!g_objUsed[i] && !g_objHidden[i])
        {
         ObjectSetInteger(0, g_objName[i], OBJPROP_TIMEFRAMES, OBJ_NO_PERIODS);
         g_objHidden[i] = true;
         g_dirty = true;
        }
  }

void MoveAll()
  {
   for(int i = 0; i < g_objN; i++)
     {
      if(g_objHidden[i])
         continue;
      SI(i, 0, OBJPROP_XDISTANCE, g_px + g_objRX[i]);
      SI(i, 1, OBJPROP_YDISTANCE, g_py + g_objRY[i]);
     }
  }

void ClampPos()
  {
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   int maxX = cw - S(PW), maxY = ch - S(44);      // l'en-tête reste toujours atteignable
   if(g_px > maxX) g_px = maxX;
   if(g_py > maxY) g_py = maxY;
   if(g_px < 0) g_px = 0;
   if(g_py < 0) g_py = 0;
  }

void DefaultPos()
  {
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   int m = S(8);
   bool right  = (InpPanelCorner == CORNER_RIGHT_UPPER || InpPanelCorner == CORNER_RIGHT_LOWER);
   bool bottom = (InpPanelCorner == CORNER_LEFT_LOWER  || InpPanelCorner == CORNER_RIGHT_LOWER);
   g_px = right  ? cw - S(PW) - m : m;
   g_py = bottom ? ch - S(g_collapsed ? HDR : g_H) - m : m;
   if(InpPanelX >= 0)
      g_px = InpPanelX;
   if(InpPanelY >= 0)
      g_py = InpPanelY;
   ClampPos();
  }

void ZoneAdd(const int id, const int x, const int y, const int w, const int h)
  {
   if(g_zN >= Z_MAX)
      return;
   g_zX[g_zN] = x; g_zY[g_zN] = y; g_zW[g_zN] = w; g_zH[g_zN] = h; g_zId[g_zN] = id;
   g_zN++;
  }

int ZoneAt(const int mx, const int my)
  {
   double dx = (mx - g_px) / g_k, dy = (my - g_py) / g_k;
   for(int i = 0; i < g_zN; i++)
      if(dx >= g_zX[i] && dx < g_zX[i] + g_zW[i] && dy >= g_zY[i] && dy < g_zY[i] + g_zH[i])
         return g_zId[i];
   return -1;
  }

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
   ObjectSetInteger(0, n, OBJPROP_COLOR, C_FRAME_DRAG);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_ZORDER, 999);
  }

void SavePos()
  {
   GlobalVariableSet(g_gv + "_x", g_px);
   GlobalVariableSet(g_gv + "_y", g_py);
   GlobalVariableSet(g_gv + "_c", g_collapsed ? 1 : 0);
   GlobalVariableSet("FAP_last_x", g_px);         // v1.14 : nouveau graphique = dernière mise en page
   GlobalVariableSet("FAP_last_y", g_py);
   int f = 0;
   for(int i = 0; i < NSEC; i++)
      if(g_fold[i])
         f |= (1 << i);
   GlobalVariableSet(g_gv + "_f", f);
  }

void LoadPos()
  {
   if(GlobalVariableCheck(g_gv + "_c"))
      g_collapsed = (GlobalVariableGet(g_gv + "_c") > 0.5);
   if(GlobalVariableCheck(g_gv + "_f"))
     {
      int f = (int)GlobalVariableGet(g_gv + "_f");
      for(int i = 0; i < NSEC; i++)
         g_fold[i] = ((f & (1 << i)) != 0);
     }
   bool own = GlobalVariableCheck(g_gv + "_x") && GlobalVariableCheck(g_gv + "_y");
   if(own || (GlobalVariableCheck("FAP_last_x") && GlobalVariableCheck("FAP_last_y")))
     {
      g_px = (int)GlobalVariableGet(own ? g_gv + "_x" : "FAP_last_x");
      g_py = (int)GlobalVariableGet(own ? g_gv + "_y" : "FAP_last_y");
      int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      int ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      if(g_px < 0 || g_py < 0 || g_px > cw - S(40) || g_py > ch - S(40))
         DefaultPos();
      else
         ClampPos();
     }
   else
      DefaultPos();
  }

void DrawPanel();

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

void OnZone(const int z)
  {
   if(z >= Z_FOLD && z < Z_FOLD + NSEC)
     {
      g_fold[z - Z_FOLD] = !g_fold[z - Z_FOLD];
      SavePos();
     }
   DrawPanel();
  }

// clic ou glisser sur l'en-tête : le panneau passe devant l'autre indicateur
// (MT5 dessine par-dessus les objets créés en dernier : on recrée donc le panneau)
void BringToFront()
  {
   SetFront();
   ObjectsDeleteAll(0, PFX, -1, -1);
   g_objN = 0;
   ArrayFree(g_objName);
   ArrayFree(g_objRX);
   ArrayFree(g_objRY);
   ArrayFree(g_objUsed);
   ArrayFree(g_objHidden);
   ArrayFree(g_oI);
   ArrayFree(g_oS);
   g_objMap.Clear();
   if(g_dockHidden)
      return;
   DrawPanel();
  }

void HandleMouse(const int mx, const int my, const uint flags)
  {
   bool left = ((flags & 1) == 1);
   g_lastMouseMs = NowMs();
   if(left && !g_prevLeft && !g_drag && OtherCovers(mx, my))
     {
      g_pressX = -99999;                      // le relâchement ne comptera pas comme un clic
      g_pressY = -99999;
      g_prevLeft = left;
      return;
     }
   if(left && !g_prevLeft && !g_drag)
     {
      g_pressX = mx;
      g_pressY = my;
      double dx = (mx - g_px) / g_k, dy = (my - g_py) / g_k;
      bool inHeader = (dx >= 0 && dx <= PW && dy >= 0 && dy <= 42);
      bool onButtons = (dx >= PW - 150);
      if(inHeader && !onButtons && !Docked())   // v1.16 : dans l'onglet de l'Analyste, c'est l'Analyste qui se déplace
        {
         g_drag = true;
         g_dragMoved = false;
         g_dragDX = mx - g_px;
         g_dragDY = my - g_py;
         ChartSetInteger(0, CHART_MOUSE_SCROLL, false);
         GhostCreate();
         ChartRedraw();
        }
     }
   else if(left && g_drag)
     {
      ulong nowm = NowMs();
      if(nowm - g_lastMoveMs < 15)
        {
         g_prevLeft = left;
         return;
        }
      g_lastMoveMs = nowm;
      int ox = g_px, oy = g_py;
      g_px = mx - g_dragDX;
      g_py = my - g_dragDY;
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
         g_px = mx - g_dragDX;
         g_py = my - g_dragDY;
         ClampPos();
         MoveAll();
         SavePos();
         g_ignoreClickUntil = NowMs() + 400;
        }
      BringToFront();
     }
   else if(!left && g_prevLeft && !g_drag)
     {
      if(MathAbs(mx - g_pressX) < 4 && MathAbs(my - g_pressY) < 4 && NowMs() > g_ignoreClickUntil)
        {
         int z = ZoneAt(mx, my);
         if(z >= 0)
            OnZone(z);
        }
     }
   g_prevLeft = left;
  }

//----------------------------- dessin ------------------------------
int SectionTitle(const string id, const int y, const int idx, const string title, const string sub)
  {
   Rect(id + "_b", 1, y, PW - 2, 20, C_HEAD, C_HEAD);
   Text(id + "_g", XL, y + 4, g_fold[idx] ? G_ST : G_DN, C_T3, FONT_SYM, 7);
   Text(id + "_t", XL + 14, y + 3, title, C_T2, FONT_BOLD, 8);
   if(sub != "")
      Text(id + "_s", XR, y + 4, Fit(sub, FONT_TXT, 7, 200), C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
   ZoneAdd(Z_FOLD + idx, 0, y, PW, 20);
   return y + 24;
  }

// ligne « libellé ... valeur »
int KV(const string id, const int y, const string k, const string v, const color cv, const bool numFont = true)
  {
   Text(id + "_k", XL, y, k, C_T3, FONT_TXT, 8);
   Text(id + "_v", XR, y, v, cv, numFont ? FONT_NUM : FONT_BOLD, 8, ANCHOR_RIGHT_UPPER);
   return y + 18;
  }

// texte sur plusieurs lignes, coupé aux espaces
int Wrap(const string id, int y, const string txt, const color c, const string font, const int pt, const int lh)
  {
   if(txt == "")
      return y;
   string words[];
   int nw = StringSplit(txt, ' ', words);
   string line = "";
   int k = 0;
   for(int i = 0; i < nw; i++)
     {
      string test = (line == "") ? words[i] : line + " " + words[i];
      if(line != "" && TW(test, font, pt) > PW - 2 * XL - 8)
        {
         Text(id + IntegerToString(k), XL, y, line, c, font, pt);
         y += lh;
         k++;
         line = words[i];
        }
      else
         line = test;
     }
   if(line != "")
     {
      Text(id + IntegerToString(k), XL, y, line, c, font, pt);
      y += lh;
     }
   return y;
  }

color ScoreCol(const int s) { return (s > 0) ? C_BULL : (s < 0 ? C_BEAR : C_T3); }

// titre de bloc dans une colonne (cliquable pour replier)
int SecT(const string id, const int x, const int y, const int w, const int idx, const string title, const string sub)
  {
   Rect(id + "_b", x, y, w, 19, C_HEAD, C_HEAD);
   Text(id + "_g", x + 4, y + 4, g_fold[idx] ? G_ST : G_DN, C_T3, FONT_SYM, 7);
   Text(id + "_t", x + 17, y + 3, title, C_T2, FONT_BOLD, 8);
   if(sub != "")
     {
      int tw = TW(title, FONT_BOLD, 8);
      Text(id + "_s", x + w - 4, y + 4, Fit(sub, FONT_TXT, 7, w - tw - 34), C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
     }
   ZoneAdd(Z_FOLD + idx, x, y, w, 19);
   return y + 23;
  }

// ligne « libellé ... valeur » dans une colonne
int KVc(const string id, const int x, const int y, const int w, const string k, const string v, const color cv,
        const bool numFont = true)
  {
   string vf = numFont ? FONT_NUM : FONT_BOLD;
   int vw = TW(v, vf, 8);
   Text(id + "_k", x + 3, y, Fit(k, FONT_TXT, 8, w - vw - 12), C_T3, FONT_TXT, 8);
   Text(id + "_v", x + w - 3, y, v, cv, vf, 8, ANCHOR_RIGHT_UPPER);
   return y + 16;
  }

// texte coupé aux espaces dans une colonne
int WrapC(const string id, const int x, int y, const int w, const string txt, const color c, const string font,
          const int pt, const int lh)
  {
   if(txt == "")
      return y;
   string words[];
   int nw = StringSplit(txt, ' ', words);
   string line = "";
   int k = 0;
   for(int i = 0; i < nw; i++)
     {
      string test = (line == "") ? words[i] : line + " " + words[i];
      if(line != "" && TW(test, font, pt) > w - 8)
        {
         Text(id + IntegerToString(k), x + 3, y, line, c, font, pt);
         y += lh;
         k++;
         line = words[i];
        }
      else
         line = test;
     }
   if(line != "")
     {
      Text(id + IntegerToString(k), x + 3, y, line, c, font, pt);
      y += lh;
     }
   return y;
  }

void DrawPanel()
  {
   if(!InpShowPanel)
      return;
   if(DockSync(false))                     // v1.17 : onglet Analyste choisi → rien à dessiner (MAJ, clics, recalcul compris)
      return;
   BeginPass();
   g_zN = 0;
   double pip = Pip();

   // ================= en-tête =================
   Rect("bg", 0, 0, PW, g_H, C_BG, C_LINE);
   Rect("hd", 0, 0, PW, HDR, C_HEAD, C_LINE);
   Text("h_t", XL, 7, "FOREXAVERAGE · PIVOTS × CARBURANT", C_T2, FONT_BOLD, 8);
   Btn("bam", PW - 146, 6, 26, 18, "A-", C_CTL, C_T1, C_LINE, FONT_BOLD, 7);
   Btn("bap", PW - 116, 6, 26, 18, "A+", C_CTL, C_T1, C_LINE, FONT_BOLD, 7);
   Btn("bmaj", PW - 84, 6, 42, 18, "MAJ", C_CTL, C_T1, C_LINE, FONT_TXT, 7);
   Btn("bcol", PW - 36, 6, 26, 18, g_collapsed ? "+" : "-", C_CTL, C_T1, C_LINE, FONT_BOLD, 8);
   string pname = (g_cp >= 0) ? g_p[g_cp].name : _Symbol;
   Text("h_s", XL, 25, pname + "  M5", C_T1, FONT_NUMB, 11);
   string side;
   color sc = C_T3;
   if(g_inGrid >= 0)
     {
      side = g_gName[g_inGrid] + " · " + (g_dir > 0 ? "ACHAT" : "VENTE");
      sc = (g_dir > 0) ? C_BULL : C_BEAR;
     }
   else
      side = g_duelReady ? "HORS GRILLE" : "...";
   Text("h_d", 150, 28, side, sc, FONT_BOLD, 9);
   string tm = TimeToString(ServerToBenin(g_evalT), TIME_MINUTES) + " Bénin · séance : " + g_sess;
   if(InpReplay)
      tm = "REJEU " + TimeToString(ServerToBenin(g_evalT), TIME_DATE | TIME_MINUTES) + " · séance : " + g_sess;
   else if(!g_dataOk && g_duelReady)
      tm += " · données anciennes";
   Text("h_tm", XL, 45, tm, InpReplay ? C_BLUE : C_T3, FONT_NUM, 8);
   Text("h_v", PW - 100, 27, g_vTitle == "HORS GRILLE" ? "pas de signal" : g_vTitle, g_vCol, FONT_BOLD, 11, ANCHOR_RIGHT_UPPER);
   if(g_scN > 0)
     {
      int i0 = g_scOrd[0];
      Text("h_sc", PW - 100, 45, "scénario en tête : " + g_sc[i0].key + " · " + g_sc[i0].name + " (" +
           IntegerToString(g_sc[i0].ok) + "/" + IntegerToString(g_sc[i0].tot) + ")", g_sc[i0].col, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
     }
   string ind = (g_inGrid < 0 && g_cp >= 0) ? "sens indicatif : " + (g_dir > 0 ? "achat" : "vente") : "";
   int yEnd = HDR;

   if(!g_collapsed)
     {
      int x1 = 10, w1 = 236, x2 = 256, w2 = 240, x3 = 506, w3 = 244;
      // ================= décision : les critères de l'étude, en tête =================
      int yd = SecT("s9", 10, HDR + 6, PW - 20, 9, "DÉCISION · " + IntegerToString(g_crOkN) + "/" + IntegerToString(g_crN) + " critères",
                    "fenêtres, faible installée, forte déjà là, duel, alignement, étirement, place");
      if(!g_fold[9])
        {
         if(g_crN == 0)
           {
            Text("dc_none", 13, yd, g_decTitle + (g_decObj != "" ? " · " + g_decObj : ""), C_T3, FONT_TXT, 8);
            yd += 18;
           }
         else
           {
            for(int i = 0; i < g_crN; i++)
              {
               int cx = (i < 4) ? 10 : 385, cy = yd + (i % 4) * 16;
               string did = "dc" + IntegerToString(i);
               Text(did + "_m", cx + 3, cy, g_crOk[i] ? "OK" : "X", g_crOk[i] ? C_BULL : C_BEAR, FONT_BOLD, 8);
               Text(did + "_t", cx + 26, cy, Fit(g_crTxt[i], FONT_TXT, 8, 340), g_crOk[i] ? C_T1 : C_T2, FONT_TXT, 8);
              }
            Text("dc_v", 388, yd + 3 * 16 - 1, Fit(g_decTitle, FONT_BOLD, 10, 360), g_decCol, FONT_BOLD, 10);
            yd += 4 * 16 + 2;
            Text("dc_o", 13, yd, Fit(g_decObj, FONT_TXT, 8, PW - 30), C_T2, FONT_TXT, 8);
            yd += 20;
           }
         if(FadFresh() && g_strong >= 0 && g_weak >= 0)
           {
            for(int s2 = 0; s2 < 2; s2++)
              {
               string cn = CCY[s2 == 0 ? g_strong : g_weak];
               int lv = FadLevel(cn);
               Text("fd_" + IntegerToString(s2), 13, yd, Fit("Devises · " + FadLine(cn), FONT_TXT, 8, PW - 30),
                    lv == 2 ? C_BEAR : (lv == 1 ? C_WARN : (lv == -1 ? C_BULL : C_T2)), FONT_TXT, 8);
               yd += 15;
              }
            yd += 4;
           }
         if(InpAlertOn && !InpReplay)
           {
            Text("al_h", 13, yd, g_alLogN == 0 ? "Alertes : rien pour l'instant (niveaux surveillés : " +
                 (InpAlertScope == AL_GRID ? "paire du graphique + grille)" : "paire du graphique)") : "Dernières alertes :", C_T3, FONT_TXT, 7);
            yd += 14;
            for(int i = 0; i < g_alLogN; i++)
              {
               Text("al_" + IntegerToString(i), 13, yd, Fit(g_alLog[i], FONT_TXT, 7, PW - 30), i == 0 ? C_WARN : C_T2, FONT_TXT, 7);
               yd += 13;
              }
            yd += 4;
           }
        }
      int ya = yd + 2, yb = yd + 2, yc = yd + 2;

      // ================= colonne 1 : duel + grille =================
      ya = SecT("s0", x1, ya, w1, 0, "DUEL", "depuis l'ouverture D1");
      if(!g_fold[0])
        {
         if(!g_duelReady)
           {
            Text("d_w", x1 + 3, ya, "Données : " + IntegerToString(g_duelLoaded) + "/28 paires", C_WARN, FONT_TXT, 8);
            ya += 18;
           }
         else
           {
            for(int r = 0; r < 8; r++)
              {
               int c = g_order[r];
               bool mine = (g_cp >= 0 && (c == g_p[g_cp].b || c == g_p[g_cp].q));
               color bg = C_BG;
               if(r < 2)
                  bg = mine ? C_BULL_BD : C_BULL_BG;
               else if(r > 5)
                  bg = mine ? C_BEAR_BD : C_BEAR2_BG;
               else if(mine)
                  bg = C_CTL;
               string rid = "d" + IntegerToString(r);
               Rect(rid + "_bg", x1, ya - 1, w1, 16, bg, bg);
               Text(rid + "_r", x1 + 3, ya, IntegerToString(r + 1), C_T3, FONT_NUM, 8);
               Text(rid + "_c", x1 + 16, ya, CCY[c], C_T1, FONT_BOLD, 8);
               Rect(rid + "_tr", x1 + 50, ya + 5, 46, 5, C_LINE, C_LINE);
               color fc = r < 2 ? C_BULL : (r > 5 ? C_BEAR : C_T4);
               if(g_wins[c] > 0)
                  Rect(rid + "_fl", x1 + 50, ya + 5, 46 * g_wins[c] / 7, 5, fc, fc);
               Text(rid + "_w", x1 + 102, ya, IntegerToString(g_wins[c]) + "/7", C_T1, FONT_NUM, 8);
               Text(rid + "_a", x1 + 172, ya, SNum(g_avg[c], 2) + "%", g_avg[c] >= 0 ? C_BULL : C_BEAR, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
               string role = "";
               if(r == 0) role = "forte n°1";
               if(r == 1) role = "forte n°2";
               if(r == 6) role = "faible n°2";
               if(r == 7) role = "faible n°1";
               if(role != "")
                  Text(rid + "_ro", x1 + 178, ya + 1, role, mine ? C_T1 : C_T3, FONT_TXT, 7);
               ya += 16;
              }
            ya += 4;
           }
        }
      ya = SecT("s1", x1, ya, w1, 1, "GRILLE", "2×2 exclu");
      if(!g_fold[1] && g_duelReady)
        {
         for(int k = 0; k < 3; k++)
           {
            int pk = g_pi[g_gS[k]][g_gW[k]];
            bool buy = (g_p[pk].b == g_gS[k]);
            string gid = "g" + IntegerToString(k);
            color gb = (k == g_inGrid) ? C_PRICE : C_BG;
            Rect(gid + "_bg", x1, ya - 1, w1, 17, gb, gb);
            Text(gid + "_t", x1 + 3, ya, g_gName[k], C_T3, FONT_TXT, 8);
            Text(gid + "_p", x1 + 34, ya, g_p[pk].name, C_T1, FONT_NUMB, 8);
            Text(gid + "_s", x1 + 104, ya, buy ? "achat" : "vente", buy ? C_BULL : C_BEAR, FONT_TXT, 8);
            Text(gid + "_v", x1 + w1 - 3, ya, SNum(g_pct[pk], 2) + " %", g_pct[pk] >= 0 ? C_BULL : C_BEAR, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
            ya += 17;
           }
         string st = (g_inGrid >= 0) ? "paire du graphique autorisée (" + g_gName[g_inGrid] + ")" : "paire du graphique HORS GRILLE";
         Text("g_st", x1 + 3, ya + 2, Fit(st, FONT_TXT, 8, w1 - 6), g_inGrid >= 0 ? C_BULL : C_T2, FONT_TXT, 8);
         ya += 22;
        }

      // ================= colonne 2 : niveaux + retest =================
      string psub = g_pivOk ? "pivots du " + TimeToString(g_prevDayT, TIME_DATE) : "";
      yb = SecT("s2", x2, yb, w2, 2, "NIVEAUX DU JOUR", psub);
      if(!g_fold[2] && g_anaOk)
        {
         bool placed = false;
         for(int j = g_Ln - 1; j >= -1; j--)
           {
            if(!placed && (j < 0 || g_L[j] <= g_price))
              {
               Rect("pv_pbg", x2, yb - 1, w2, 18, C_PRICE, C_PRICE);
               Text("pv_pl", x2 + 3, yb + 1, "PRIX", C_BLUE, FONT_TXT, 7);
               Text("pv_pp", x2 + 64, yb, Px(g_price), C_T1, FONT_NUMB, 9);
               yb += 19;
               placed = true;
              }
            if(j < 0)
               break;
            string vid = "pv" + IntegerToString(j);
            bool isNext = (j == g_next);
            color lb = isNext ? C_WARN_BG : C_BG;
            Rect(vid + "_bg", x2, yb - 1, w2, 16, lb, lb);
            Text(vid + "_n", x2 + 3, yb, g_LN[j], KColor(g_LK[j]), FONT_BOLD, 8);
            Text(vid + "_p", x2 + 64, yb, Px(g_L[j]), isNext ? C_T1 : C_T2, isNext ? FONT_NUMB : FONT_NUM, 8);
            Text(vid + "_d", x2 + 170, yb, SNum((g_L[j] - g_price) / pip, 1) + " p", isNext ? C_T1 : C_T3, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
            string tag = "";
            color tc = C_T3;
            if(j == g_behind)
               tag = "derrière";
            if(isNext)
              {
               tag = "prochain";
               tc = C_WARN;
              }
            if(j == g_rtLvl && g_rtState == 1)
              {
               tag = "tenue";
               tc = C_BULL;
              }
            if(j == g_rtLvl && g_rtState == 2)
              {
               tag = "fausse cass.";
               tc = C_BEAR;
              }
            if(tag != "")
               Text(vid + "_tg", x2 + 176, yb + 1, Fit(tag, FONT_TXT, 7, w2 - 179), tc, FONT_TXT, 7);
            yb += 16;
           }
         yb += 4;
        }
      yb = SecT("s6", x2, yb, w2, 6, "RETEST M5", ind != "" ? ind : "dernières " + IntegerToString(InpRetestBars * 5 / 60) + " h");
      if(!g_fold[6] && g_anaOk)
        {
         if(g_rtState == 0)
            yb = WrapC("r1", x2, yb, w2, "Aucune cassure de niveau dans le sens récemment.", C_T3, FONT_TXT, 8, 16);
         else
           {
            string bt = TimeToString(ServerToBenin(g_rtTime), TIME_MINUTES);
            StringReplace(bt, ":", "h");
            yb = WrapC("r1", x2, yb, w2, "Cassure de " + g_LN[g_rtLvl] + " à " + bt + ", dernière clôture " + Px(g_rtClose) +
                       ((g_rtState == 1) == (g_dir > 0) ? " au-dessus." : " en dessous."), C_T3, FONT_TXT, 8, 16);
            Text("r2", x2 + 3, yb, g_rtState == 1 ? "Cassure tenue" : "FAUSSE cassure de " + g_LN[g_rtLvl],
                 g_rtState == 1 ? C_BULL : C_BEAR, FONT_BOLD, 8);
            yb += 18;
           }
        }

      // ================= colonne 3 : ADR + carburant + étirement =================
      yc = SecT("s3", x3, yc, w3, 3, "ADR " + IntegerToString(InpAdrDays) + " · BUDGET",
                (g_anaOk && g_adrN < InpAdrDays) ? IntegerToString(g_adrN) + " jours seulement" : "");
      if(!g_fold[3] && g_anaOk && g_adr > 0)
        {
         yc = KVc("a1", x3, yc, w3, "ADR / amplitude du jour", Num(g_adr / pip, 1) + " / " + Num((g_dayHi - g_dayLo) / pip, 1) + " p", C_T1);
         color zc = C_BULL;
         string zt = "large marge";
         if(g_adrPct >= InpAdrWide) { zc = C_T1;   zt = "correct"; }
         if(g_adrPct >= InpAdrOk)   { zc = C_WARN; zt = "prudence"; }
         if(g_adrPct >= InpAdrFull) { zc = C_BEAR; zt = "journée pleine"; }
         Rect("a_tr", x3 + 3, yc + 1, w3 - 6, 6, C_LINE, C_LINE);
         int fw = (int)MathRound((w3 - 6) * MathMin(100.0, g_adrPct) / 100.0);
         if(fw > 0)
            Rect("a_fl", x3 + 3, yc + 1, fw, 6, zc, zc);
         yc += 11;
         Text("a2_k", x3 + 3, yc, Num(g_adrPct, 0) + " % consommé · " + zt, zc, FONT_BOLD, 8);
         yc += 16;
         yc = KVc("a3", x3, yc, w3, "Marge dans le sens (" + (g_dir > 0 ? "achat" : "vente") + ")", Num(g_margin / pip, 1) + " p", C_T1);
         if(g_next >= 0)
            yc = KVc("a4", x3, yc, w3, g_LN[g_next] + " dans le budget ?",
                     (g_inBudget ? "OUI · " + Num(g_distNext / pip, 1) + " <= " : "NON · " + Num(g_distNext / pip, 1) + " > ") + Num(g_margin / pip, 1),
                     g_inBudget ? C_BULL : C_BEAR);
         else
            yc = KVc("a4", x3, yc, w3, "Prochain niveau", "aucun dans le sens", C_T3, false);
         yc += 4;
        }
      yc = SecT("s4", x3, yc, w3, 4, "CARBURANT M5", ind != "" ? ind : "bougie clôturée");
      if(!g_fold[4] && g_anaOk)
        {
         string fk[3] = {"MACD", "RSI", "ROC"};
         string ft[3];
         int fs[3];
         ft[0] = g_tMacd; ft[1] = g_tRsi; ft[2] = g_tRoc;
         fs[0] = g_sMacd; fs[1] = g_sRsi; fs[2] = g_sRoc;
         for(int i = 0; i < 3; i++)
           {
            string fid = "f" + IntegerToString(i);
            Text(fid + "_k", x3 + 3, yc, fk[i], C_T1, FONT_BOLD, 8);
            Text(fid + "_t", x3 + 44, yc, Fit(ft[i], FONT_TXT, 7, w3 - 44 - 26), C_T3, FONT_TXT, 7);
            Text(fid + "_v", x3 + w3 - 3, yc, SNum(fs[i], 0), ScoreCol(fs[i]), FONT_NUMB, 8, ANCHOR_RIGHT_UPPER);
            yc += 16;
           }
         color fc2 = (g_score >= InpScoreGo) ? C_BULL : (g_score <= InpScoreExit ? C_BEAR : C_WARN);
         Rect("f_ln", x3 + 3, yc, w3 - 6, 1, C_LINE, C_LINE);
         yc += 4;
         Text("f4_k", x3 + 3, yc, "Score", C_T1, FONT_BOLD, 8);
         Text("f4_v", x3 + w3 - 3, yc, SNum(g_score, 0) + " / 3", fc2, FONT_NUMB, 9, ANCHOR_RIGHT_UPPER);
         yc += 20;
        }
      yc = SecT("s5", x3, yc, w3, 5, "ÉTIREMENT MM" + IntegerToString(InpMaPeriod), "hors score");
      if(!g_fold[5] && g_anaOk)
        {
         color c5 = (g_d5 < 0) ? C_BEAR : (g_d5 >= InpStretch1 ? C_WARN : C_T1);
         yc = KVc("e1", x3, yc, w3, "M5 · MM " + Px(g_ma5), SNum(g_d5, 1) + " ATR", c5);
         if(g_m15Ok)
           {
            color c15 = (g_d15 < 0) ? C_BEAR : (g_d15 >= InpStretch1 ? C_WARN : C_T1);
            yc = KVc("e2", x3, yc, w3, "M15 · MM " + Px(g_ma15), SNum(g_d15, 1) + " ATR", c15);
           }
         string lt;
         color lc;
         if(g_d5 < 0)                 { lt = "mauvais côté de la MM"; lc = C_BEAR; }
         else if(g_d5 < InpStretch1)  { lt = "normal"; lc = C_T1; }
         else if(g_d5 < InpStretch2)  { lt = "étiré · correction possible"; lc = C_WARN; }
         else                         { lt = "très étiré"; lc = C_BEAR; }
         yc = KVc("e3", x3, yc, w3, "Lecture", lt, lc, false);
         string ftx;
         color fcol = C_T1;
         if(g_d5 < InpStretch1)  { ftx = "sans objet"; fcol = C_T3; }
         else if(g_stN < 20)     { ftx = "peu de cas (" + IntegerToString(g_stN) + ")"; fcol = C_T3; }
         else                    ftx = IntegerToString((int)MathRound(100.0 * g_stK / g_stN)) + " % · " + IntegerToString(g_stN) + " cas";
         yc = KVc("e4", x3, yc, w3, "Correction à cet écart", ftx, fcol);
         yc += 4;
        }

      int y1 = (int)MathMax(ya, MathMax(yb, yc)) + 4;

      // ================= radar d'ancrage =================
      if(InpShowAnchor)
        {
         string asub = g_anOk ? "ancre : " + CCY[g_order[0]] + " n°1 · " + CCY[g_order[7]] + " n°8 · classés par critères remplis" : "";
         y1 = SecT("s10", 10, y1, PW - 20, 10, "RADAR D'ANCRAGE · 1×(8,7,6) · (2,3)×8", asub);
         if(!g_fold[10])
           {
            if(!g_anOk)
              {
               Text("an_w", 13, y1, "Duel en chargement.", C_T3, FONT_TXT, 8);
               y1 += 18;
              }
            else
              {
               int ax = 10;
               Text("an_c0", ax + 3, y1, "combo", C_T4, FONT_TXT, 7);
               Text("an_c1", ax + 46, y1, "paire", C_T4, FONT_TXT, 7);
               Text("an_c2", ax + 140, y1, "duel", C_T4, FONT_TXT, 7);
               Text("an_c3", ax + 290, y1, "déjà fait", C_T4, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
               Text("an_c4", ax + 300, y1, "prochain niveau", C_T4, FONT_TXT, 7);
               Text("an_c5", ax + 420, y1, "pips", C_T4, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
               Text("an_c6", ax + 456, y1, "ATR", C_T4, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
               Text("an_c7", ax + 468, y1, "F / M", C_T4, FONT_TXT, 7);
               Text("an_c8", ax + 512, y1, "faible", C_T4, FONT_TXT, 7);
               Text("an_c9", ax + 564, y1, "forte -1h", C_T4, FONT_TXT, 7);
               Text("an_cA", ax + 622, y1, "cassure", C_T4, FONT_TXT, 7);
               Text("an_cB", ax + 737, y1, "critères", C_T4, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
               y1 += 14;
               for(int r = 0; r < g_anN; r++)
                 {
                  AnchorRow a = g_an[g_anOrd[r]];
                  string rid = "an" + IntegerToString(r);
                  color bg = (a.ok && a.p == g_cp) ? C_PRICE : ((r == 0 && a.ok && a.crOk >= 6) ? C_BULL_BG : C_BG);
                  Rect(rid + "_bg", ax, y1 - 1, PW - 20, 16, bg, bg);
                  Text(rid + "_k", ax + 3, y1, a.name, C_T2, FONT_BOLD, 8);
                  if(!a.ok)
                    {
                     Text(rid + "_n", ax + 46, y1, "données en chargement...", C_T3, FONT_TXT, 7);
                     y1 += 16;
                     continue;
                    }
                  color dc = (a.dir > 0) ? C_BULL : C_BEAR;
                  Text(rid + "_n", ax + 46, y1, g_p[a.p].name + (a.dir > 0 ? " achat" : " vente"), dc, FONT_NUMB, 8);
                  Text(rid + "_d", ax + 140, y1, CCY[a.S] + " " + IntegerToString(g_wins[a.S]) + "/7 · " + CCY[a.W] + " " +
                       IntegerToString(g_wins[a.W]) + "/7", C_T2, FONT_NUM, 7);
                  color jc = (a.done >= InpAncMaxDone) ? C_WARN : (a.done < 0 ? C_BEAR : C_T1);
                  Text(rid + "_j", ax + 290, y1, Num(a.done, 0) + " %", jc, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
                  Text(rid + "_l", ax + 300, y1, a.lvl >= 0 ? LV9[a.lvl] : "aucun", C_T2, FONT_TXT, 7);
                  color rc = (a.room == 0) ? C_BULL : C_WARN;
                  Text(rid + "_p", ax + 420, y1, a.lvl >= 0 ? Num(a.dist, 1) : Num(a.margin, 1), rc, FONT_NUM, 8, ANCHOR_RIGHT_UPPER);
                  Text(rid + "_a", ax + 456, y1, a.lvl >= 0 ? Num(a.distAtr, 1) : "-", rc, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
                  bool al4 = a.alOk && a.f == 4 && a.m == 4;
                  Text(rid + "_f", ax + 468, y1, a.alOk ? IntegerToString(a.f) + " / " + IntegerToString(a.m) : "...", al4 ? C_BULL : C_T2, FONT_NUM, 7);
                  Text(rid + "_w", ax + 512, y1, IntegerToString(a.wAge) + " min", a.wAge >= InpWeakAgeMin ? C_BULL : C_T2, FONT_NUM, 7);
                  bool sOk = a.sAgo >= 0 && a.sAgo <= MathMax(1, a.sR);
                  Text(rid + "_s", ax + 564, y1, a.sAgo >= 0 ? "n°" + IntegerToString(a.sAgo + 1) : "-", sOk ? C_BULL : C_T2, FONT_NUM, 7);
                  Text(rid + "_b", ax + 622, y1, a.brk >= 0 ? LV9[a.brkLvl] + " il y a " + IntegerToString(a.brk) + " min" : "-",
                       a.brk >= 0 ? C_BLUE : C_T4, FONT_TXT, 7);
                  color cc = (a.crOk == 7) ? C_BULL : (a.crOk >= 5 ? C_WARN : C_T3);
                  Text(rid + "_c", ax + 737, y1, IntegerToString(a.crOk) + "/7", cc, FONT_NUMB, 8, ANCHOR_RIGHT_UPPER);
                  y1 += 16;
                 }
               // le meilleur candidat : ce qui manque
               AnchorRow b = g_an[g_anOrd[0]];
               string bl;
               if(!b.ok)
                  bl = "Candidats en chargement.";
               else if(b.crOk == 7)
                  bl = "Meilleur : " + b.name + " " + g_p[b.p].name + (b.dir > 0 ? " achat" : " vente") + " · 7/7 : entrée possible à la cassure M3" +
                       (b.lvl >= 0 ? ", objectif " + LV9[b.lvl] + " à " + Num(b.dist, 1) + " p." : ".");
               else
                  bl = "Meilleur : " + b.name + " " + g_p[b.p].name + " (" + IntegerToString(b.crOk) + "/7) · il manque : " + b.miss + ".";
               y1 = WrapC("an_best", 10, y1 + 2, PW - 20, bl, b.ok && b.crOk == 7 ? C_BULL : C_T1, FONT_TXT, 8, 15);
               y1 = WrapC("an_note", 10, y1, PW - 20,
                          "Information, pas un signal : sur 18 jours, choisir la paire par la place ou le combo ne battait pas le hasard. " +
                          "Seuls comptent les critères (heure, faible installée, sortie à l'objectif). Pas plus d'une position par devise.",
                          C_T3, FONT_TXT, 7, 13);
               y1 += 4;
              }
           }
        }

      // ================= rangée 2 : contraintes du groupe =================
      if(InpShowGroups)
        {
         y1 = SecT("s7", 10, y1, PW - 20, 7, "CONTRAINTES DU GROUPE",
                   "mur : moins de " + Num(InpWallAtr, 1) + " ATR M15 · vert : plus de place · bleu : paire du graphique");
         if(!g_fold[7])
           {
            if(!g_grOk)
              {
               Text("gc_w", 13, y1, "Duel en chargement.", C_T3, FONT_TXT, 8);
               y1 += 18;
              }
            else
              {
               int yg = y1;
               for(int g = 0; g < 2; g++)
                 {
                  int gx = 10 + g * 375, gw = 365, yy = y1;
                  string gid = "gc" + IntegerToString(g);
                  string head = CCY[g_gCcy[g]] + (g == 0 ? " forte : " : " faible : ") +
                                IntegerToString(g_gFree[g]) + " libres · " + IntegerToString(g_gWall[g]) + " au mur · " +
                                IntegerToString(g_gOut[g]) + " hors budget · " + IntegerToString(g_gLost[g]) + " perdus";
                  Text(gid + "_h", gx + 3, yy, Fit(head, FONT_BOLD, 8, gw - 6), g == 0 ? C_BULL : C_BEAR, FONT_BOLD, 8);
                  yy += 16;
                  Text(gid + "_c1", gx + 3, yy, "paire", C_T4, FONT_TXT, 7);
                  Text(gid + "_c2", gx + 60, yy, "sens", C_T4, FONT_TXT, 7);
                  Text(gid + "_c3", gx + 100, yy, "prochain niveau", C_T4, FONT_TXT, 7);
                  Text(gid + "_c4", gx + 214, yy, "pips", C_T4, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
                  Text(gid + "_c5", gx + 250, yy, "ATR", C_T4, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
                  Text(gid + "_c6", gx + 288, yy, "ADR", C_T4, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
                  Text(gid + "_c7", gx + 296, yy, "état", C_T4, FONT_TXT, 7);
                  yy += 14;
                  for(int k = 0; k < 7; k++)
                    {
                     GroupRow r = g_gr[g][k];
                     string rid = gid + "r" + IntegerToString(k);
                     color bg = (r.p == g_cp) ? C_PRICE : (r.p == g_gBest[g] ? C_BULL_BG : C_BG);
                     Rect(rid + "_bg", gx, yy - 1, gw, 16, bg, bg);
                     Text(rid + "_n", gx + 3, yy, g_p[r.p].name, C_T1, FONT_NUMB, 8);
                     Text(rid + "_s", gx + 60, yy, r.dir > 0 ? "achat" : "vente", r.dir > 0 ? C_BULL : C_BEAR, FONT_TXT, 7);
                     string st;
                     color sc2;
                     if(r.state < 0)       { st = "données..."; sc2 = C_T3; }
                     else if(r.state == 0) { st = "libre"; sc2 = C_BULL; }
                     else if(r.state == 1) { st = "au mur"; sc2 = C_WARN; }
                     else if(r.state == 2) { st = "hors budget"; sc2 = C_WARN; }
                     else                  { st = "duel perdu"; sc2 = C_BEAR; }
                     if(r.state >= 0)
                       {
                        Text(rid + "_l", gx + 100, yy, r.lvl >= 0 ? LV9[r.lvl] : "aucun", C_T2, FONT_TXT, 7);
                        Text(rid + "_d", gx + 214, yy, r.lvl >= 0 ? Num(r.dist, 1) : "-", C_T2, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
                        Text(rid + "_a", gx + 250, yy, r.lvl >= 0 ? Num(r.distAtr, 1) : "-", r.state == 1 ? C_WARN : C_T2, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
                        Text(rid + "_r", gx + 288, yy, Num(r.adrPct, 0) + " %", r.adrPct >= InpAdrFull ? C_BEAR : C_T2, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
                       }
                     Text(rid + "_e", gx + 296, yy, Fit(st, FONT_TXT, 7, gw - 299), sc2, FONT_TXT, 7);
                     yy += 16;
                    }
                  yg = (int)MathMax(yg, yy);
                 }
               y1 = yg + 4;
              }
           }
        }

      // ================= rangée 3 : scénarios (2 colonnes) + verdict =================
      int ys = y1;
      int yS = SecT("s8", 10, ys, 486, 8, "SCÉNARIOS", g_sessRisk != "" ? "attention : " + g_sessRisk : "classés par confiance");
      int yMax = yS;
      if(!g_fold[8])
        {
         if(g_scN == 0)
           {
            Text("sc_none", 13, yS, g_inGrid < 0 ? "Aucun scénario : paire hors grille." : "Scénarios en chargement.", C_T3, FONT_TXT, 8);
            yMax = yS + 18;
           }
         else
           {
            for(int r = 0; r < 2 && r < g_scN; r++)
              {
               int i = g_scOrd[r];
               int cx = (r == 0) ? x1 : x2, cw = (r == 0) ? w1 : w2, yy = yS;
               double ratio = (g_sc[i].tot > 0) ? (double)g_sc[i].ok / g_sc[i].tot : 0;
               string lab = (ratio >= 0.75) ? "forte" : (ratio >= 0.5 ? "moyenne" : "faible");
               color tc = (ratio >= 0.5) ? g_sc[i].col : C_T3;
               string sid = "sc" + IntegerToString(r);
               Text(sid + "_t", cx + 3, yy, Fit(g_sc[i].key + " · " + g_sc[i].name, FONT_BOLD, 9, cw - 6), tc, FONT_BOLD, 9);
               yy += 17;
               Text(sid + "_c", cx + 3, yy, "confiance " + lab + " (" + IntegerToString(g_sc[i].ok) + "/" + IntegerToString(g_sc[i].tot) + ")",
                    tc, FONT_TXT, 7);
               yy += 15;
               yy = WrapC(sid + "_a", cx, yy, cw, g_sc[i].l1, C_T1, FONT_TXT, 8, 15);
               yy = WrapC(sid + "_b", cx, yy, cw, g_sc[i].l2, C_T2, FONT_TXT, 8, 15);
               if(g_sc[i].pro != "")
                  yy = WrapC(sid + "_p", cx, yy, cw, "Pour : " + g_sc[i].pro + ".", C_BULL, FONT_TXT, 7, 13);
               if(g_sc[i].con != "")
                  yy = WrapC(sid + "_m", cx, yy, cw, "Contre : " + g_sc[i].con + ".", C_BEAR, FONT_TXT, 7, 13);
               yMax = (int)MathMax(yMax, yy);
              }
            string rest = "";
            for(int r = 2; r < g_scN; r++)
              {
               int i = g_scOrd[r];
               rest += (rest == "" ? "Ensuite : " : " · ") + g_sc[i].key + " " + g_sc[i].name + " (" +
                       IntegerToString(g_sc[i].ok) + "/" + IntegerToString(g_sc[i].tot) + ")";
              }
            if(rest != "")
               yMax = WrapC("sc_rest", 10, yMax + 4, 486, rest, C_T3, FONT_TXT, 7, 13);
           }
        }

      // verdict dans la 3e colonne
      color vbg = C_HEAD, vbd = C_LINE;
      if(g_vCol == C_BULL) { vbg = C_BULL_BG; vbd = C_BULL_BD; }
      if(g_vCol == C_WARN) { vbg = C_WARN_BG; vbd = C_WARN; }
      if(g_vCol == C_BEAR) { vbg = C_BEAR_BG; vbd = C_BEAR_BD; }
      Rect("v_bg", x3, ys, w3, 40, vbg, vbd);
      int yv = ys + 6;
      Text("v_k", x3 + 6, yv, "VERDICT", g_vCol, FONT_TXT, 7);
      yv += 13;
      Text("v_t", x3 + 6, yv, Fit(g_vTitle, FONT_BOLD, 11, w3 - 12), g_vCol, FONT_BOLD, 11);
      yv += 22;
      yv = WrapC("v_a", x3 + 3, yv, w3 - 6, g_vL1, C_T1, FONT_TXT, 8, 15);
      yv = WrapC("v_b", x3 + 3, yv, w3 - 6, g_vL2, C_T1, FONT_TXT, 8, 15);
      yv = WrapC("v_c", x3 + 3, yv, w3 - 6, g_vL3, C_T3, FONT_TXT, 7, 13);
      yv = WrapC("v_d", x3 + 3, yv, w3 - 6, g_vL4, C_WARN, FONT_TXT, 7, 13);
      yv = WrapC("v_e", x3 + 3, yv, w3 - 6, g_vL5, C_T2, FONT_TXT, 7, 13);
      yv += 6;
      SetH("v_bg", S(yv - ys));
      yEnd = (int)MathMax(yMax, yv) + 8;
     }

   g_H = g_collapsed ? HDR : yEnd;
   SetH("bg", S(g_H));
   EndPass();
   if(g_dirty)
      ChartRedraw();
   g_dirty = false;
  }

//==================================================================
//  CYCLE
//==================================================================
void RunAll()
  {
   g_evalT = EvalTime();
   ComputeDuel(g_evalT);
   ComputeGrid();
   CalcGroups(g_evalT);
   g_anaOk = (g_cp >= 0) ? Analyze(g_evalT) : false;
   if(g_anaOk && (g_linesDay != g_dayT || g_linesP != g_lv[3]))
     {
      DrawLines();
      g_linesDay = g_dayT;
      g_linesP = g_lv[3];
     }
   BuildScenarios(g_evalT);
   BuildVerdict(g_evalT);
   if(g_duelReady)
      CalcRankHistory(g_evalT);
   if(g_anaOk && g_duelReady)
      CalcAlign(g_evalT);
   BuildDecision(g_evalT);
   CalcAnchor(g_evalT);
   CheckAlerts(g_evalT);
   CheckAnchorAlerts();
   // rejeu : une fois le verdict obtenu, l'instant étudié ne change plus
   if(InpReplay && g_duelReady && g_anaOk && (!InpShowGroups || (g_grOk && g_grAll)))
      g_replayDone = true;
  }

void HardRefresh()
  {
   SetFront();                                // tout est recréé : ce panneau passe devant
   for(int i = 0; i < 28; i++)
     {
      if(!g_p[i].exists)
         continue;
      MqlRates tmp[];
      CopyRates(g_p[i].sym, PERIOD_M5, 0, 2, tmp);
      CopyRates(g_p[i].sym, PERIOD_D1, 0, 2, tmp);
     }
   ObjectsDeleteAll(0, PFX, -1, -1);
   g_objN = 0;
   ArrayFree(g_objName);
   ArrayFree(g_objRX);
   ArrayFree(g_objRY);
   ArrayFree(g_objUsed);
   ArrayFree(g_objHidden);
   ArrayFree(g_oI);
   ArrayFree(g_oS);
   g_objMap.Clear();
   g_keyT = 0;
   g_loadT = 0;
   g_n = 0;
   g_rkKey = 0;
   g_rkN = 0;
   g_alKey = 0;
   g_alOk = false;
   g_duelT = 0;
   g_duelReady = false;
   g_m15Key = 0;
   g_m15Ok = false;
   g_stKeyT = 0;
   g_linesDay = 0;
   g_replayDone = false;
   for(int i = 0; i < 28; i++)
     {
      g_cDay[i] = 0;
      g_cM15[i] = 0;
      g_cAtr15[i] = 0;
     }
   RunAll();
   DrawPanel();
  }

int OnInit()
  {
   G_DN = ShortToString(0x25BC);   // ▼
   G_ST = ShortToString(0x25BA);   // ►
   long dpi = TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   g_k = (dpi > 0 ? dpi / 96.0 : 1.0) * MathMax(70, MathMin(150, InpPanelScale)) / 100.0;
   for(int i = 0; i < NSEC; i++)
      g_fold[i] = false;
   BuildPairs();
   IndicatorSetString(INDICATOR_SHORTNAME, "ForexAverage Pivots");
   g_gv = "FAP_" + IntegerToString((int)(ChartID() % 100000));
   if(GlobalVariableCheck(g_gv + "_sca"))
      g_scaleAdj = (int)MathMax(-40, MathMin(60, GlobalVariableGet(g_gv + "_sca")));
   else if(GlobalVariableCheck("FAP_sca_last"))
      g_scaleAdj = (int)MathMax(-40, MathMin(60, GlobalVariableGet("FAP_sca_last")));
   ApplyScale();
   SetFront();
   g_prevScroll = true;
   ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
   g_prevMouseEvt = (bool)ChartGetInteger(0, CHART_EVENT_MOUSE_MOVE);
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
   ObjectsDeleteAll(0, PFX, -1, -1);
   ObjectsDeleteAll(0, PFXL, -1, -1);
   LoadPos();
   int ex = 0;
   for(int i = 0; i < 28; i++)
      if(g_p[i].exists)
         ex++;
   if(ex < 28)
      Print("Pivots : ", ex, " paires trouvées sur 28 (vérifier préfixe / suffixe)");
   if(g_cp < 0)
      Print("Pivots : la paire du graphique (", _Symbol, ") n'est pas l'une des 28 paires suivies");
   EventSetTimer(2);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(FrontId() == ME_ID)
      GlobalVariableDel(FrontGV());
   EventKillTimer();
   ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, g_prevMouseEvt);
   ObjectsDeleteAll(0, PFX, -1, -1);
   ObjectsDeleteAll(0, PFXL, -1, -1);
   ChartRedraw();
  }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[],
                const double &open[], const double &high[], const double &low[], const double &close[],
                const long &tick_volume[], const long &volume[], const int &spread[])
  {
   return rates_total;
  }

//==================================================================
//  v1.16 · ONGLET PIVOTS DU PANNEAU ANALYSTE
//  L'Analyste publie l'onglet choisi et sa position ; Pivots s'affiche juste sous son en-tête,
//  ou se cache (calculs et alertes continuent, mais plus aucun dessin).
//==================================================================
string ApGV(const string k) { return "FA_ap_" + k + "_" + IntegerToString((long)ChartID()); }

// v1.17 : l'Analyste est-il posé sur ce graphique ? (tant qu'il y est, Pivots reste dans son onglet,
// même si l'Analyste met plus de 15 s à recalculer — c'est ce qui le faisait se détacher puis revenir)
bool AnalysteHere()
  {
   int n = ChartIndicatorsTotal(0, 0);
   for(int i = 0; i < n; i++)
      if(StringFind(ChartIndicatorName(0, 0, i), "ForexAverage Analyste") == 0)
         return true;
   return false;
  }

bool Docked()
  {
   if(!InpDockAnalyste || !GlobalVariableCheck(ApGV("t")))
      return false;
   if(AnalysteHere())
      return true;
   return (TimeLocal() - (datetime)(long)GlobalVariableGet(ApGV("t")) <= 15);
  }

bool DockSync(const bool redraw)
  {
   if(!Docked())
     {
      if(g_dockHidden)
        {
         g_dockHidden = false;
         if(redraw)
            DrawPanel();
        }
      return false;
     }
   if(GlobalVariableGet(ApGV("tab")) < 0.5)
     {
      if(!g_dockHidden)
        {
         BeginPass();
         g_zN = 0;
         EndPass();
         ChartRedraw();
         g_dockHidden = true;
        }
      return true;
     }
   int nx = (int)GlobalVariableGet(ApGV("x")), ny = (int)GlobalVariableGet(ApGV("y"));
   bool was = g_dockHidden;
   g_dockHidden = false;
   if(nx != g_px || ny != g_py)
     {
      g_px = nx;
      g_py = ny;
      MoveAll();
      ChartRedraw();
     }
   if(was)
      if(redraw)
         DrawPanel();
   return false;
  }

void OnTimer()
  {
   g_lastTimerSec = (long)TimeLocal();
   DragWatchdog();
   // l'autre panneau a créé des objets par-dessus nous alors que nous sommes devant : on repasse devant
   if(GlobalVariableCheck(AskGV(ME_ID)))
     {
      GlobalVariableDel(AskGV(ME_ID));
      if(FrontId() == ME_ID && !g_drag)
         BringToFront();
     }
   if(g_newBehind)
     {
      g_newBehind = false;
      GlobalVariableSet(AskGV(OTHER_ID), 1);
     }
   if(g_replayDone)            // rejeu terminé : rien ne bouge, on ne recalcule ni ne redessine
      return;
   RunAll();
   if(DockSync())                          // v1.16 : autre onglet choisi dans l'Analyste → pas de dessin
      return;
   if(!g_drag && NowMs() - g_lastMouseMs > 300)
      DrawPanel();
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(!g_drag && g_lastTimerSec > 0 && TimeLocal() - g_lastTimerSec > 10)
     {
      EventKillTimer();
      EventSetTimer(2);
      g_lastTimerSec = (long)TimeLocal();
     }
   if(id == CHARTEVENT_MOUSE_MOVE && InpShowPanel)
     {
      HandleMouse((int)lparam, (int)dparam, (uint)StringToInteger(sparam));
      return;
     }
   if(id == CHARTEVENT_CUSTOM + 7702)       // v1.16 : l'Analyste a changé d'onglet ou bouge
     {
      DockSync();
      return;
     }
   if(id == CHARTEVENT_CHART_CHANGE)
     {
      if(!Docked())
         ClampPos();
      MoveAll();
      return;
     }
   if(id == CHARTEVENT_OBJECT_CLICK && StringFind(sparam, PFX) == 0)
     {
      if(NowMs() < g_ignoreClickUntil)
         return;
      string o = StringSubstr(sparam, StringLen(PFX));
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      if(o == "bmaj")
        {
         HardRefresh();
         return;
        }
      if(o == "bcol")
        {
         g_collapsed = !g_collapsed;
         SavePos();
         DrawPanel();
        }
      if(o == "bam" || o == "bap")
        {
         g_scaleAdj = (int)MathMax(-40, MathMin(60, g_scaleAdj + (o == "bap" ? 10 : -10)));
         GlobalVariableSet(g_gv + "_sca", g_scaleAdj);
         GlobalVariableSet("FAP_sca_last", g_scaleAdj);
         ApplyScale();
         ClampPos();
         DrawPanel();
         MoveAll();
         ChartRedraw();
        }
     }
  }
//+------------------------------------------------------------------+
