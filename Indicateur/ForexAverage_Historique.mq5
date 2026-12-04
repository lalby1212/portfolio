//+------------------------------------------------------------------+
//|                                    ForexAverage_Historique.mq5   |
//|  Indicateur d'observation : parcours de chaque devise depuis     |
//|  l'ouverture du jour (carte des rangs), journal des changements, |
//|  fiche de comportement, paires les plus stables.                 |
//|  Aucun ordre, aucun bouton de trading.                           |
//|  Même moteur de duels que le Gate, le Momentum et le Rotation.   |
//+------------------------------------------------------------------+
#property copyright "Forex Average LLC"
#property version   "1.05"
#property description "Historique des rangs des 8 devises (lecture seule)"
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

input group "=== Référence des duels ==="
input ENUM_REF_MODE  InpRefMode    = REF_HORLOGE;  // Référence (v1.04 : 23h Bénin, comme Devises)
input ENUM_REF_CLOCK InpRefClock   = REF_BENIN;    // Horloge (mode heure fixe)
input int            InpRefHour    = 23;           // Heure de référence (mode heure fixe)

input group "=== Symboles ==="
input string InpSymbolPrefix = "";    // Préfixe des symboles du courtier
input string InpSymbolSuffix = "";    // Suffixe des symboles (vide = détection auto)
input int    InpMaxStaleSec  = 60;    // Âge maximum d'un tick (secondes)
input ENUM_SRV_OFFSET InpSrvOffset = SRV_EET_US; // Décalage GMT du serveur du courtier
input int    InpSrvGmtHours  = 2;     // Décalage fixe en heures (si « manuel »)

input group "=== Historique ==="
input int    InpMinStintMin  = 10;    // Un passage plus court est fondu dans le rang précédent (minutes)
input int    InpCampPct      = 60;    // Vraie forte / vraie faible : % du temps dans le camp
input int    InpChgInstable  = 8;     // Paire instable à partir de N changements cumulés
input string InpSessions     = "01:00 Tokyo;09:00 Londres;14:00 New York"; // Repères de séance (Bénin)

input group "=== Avec Devises (v1.04) ==="
input bool   InpDockDevises  = true;  // S'afficher dans l'onglet HISTORIQUE du panneau Devises (même place)
input bool   InpInnerSwap    = false; // Départager n°1/n°2 et n°7/n°8 par leur duel direct (false = même ordre que Devises)

input group "=== Affichage ==="
input bool   InpShowPanel    = true;              // Afficher le panneau
input ENUM_BASE_CORNER InpPanelCorner = CORNER_RIGHT_LOWER; // Coin de départ
input int    InpPanelX       = -1;    // Position X de départ (-1 = automatique)
input int    InpPanelY       = -1;    // Position Y de départ (-1 = automatique)
input int    InpPanelScale   = 100;   // Taille du panneau en % (70 à 150)

//==================================================================
//  COULEURS, POLICES, GABARIT (planche « Historique des rangs »)
//==================================================================
#define C_BG         C'0x0F,0x13,0x1A'
#define C_HEAD       C'0x15,0x1A,0x22'
#define C_HEAD_DRAG  C'0x1E,0x27,0x33'
#define C_LINE       C'0x26,0x2D,0x38'
#define C_CTL        C'0x2F,0x37,0x44'
#define C_ROWLN      C'0x1A,0x20,0x29'
#define C_FRAME_DRAG C'0x9A,0xA4,0xB2'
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
#define C_INK        C'0x0F,0x13,0x1A'

#define FONT_TXT   "Segoe UI"
#define FONT_BOLD  "Segoe UI Semibold"
#define FONT_NUM   "Consolas"
#define FONT_NUMB  "Consolas Bold"
#define FONT_SYM   "Segoe UI Symbol"

#define PW        760      // largeur du panneau (px de la planche)
#define XL        10       // bord gauche du contenu
#define XR        750      // bord droit du contenu
#define PFX       "FAH_"   // préfixe de tous les objets
#define HIST_MAX  900      // bougies M5 d'historique (3 jours)
#define VIS       24       // cases visibles dans la carte
#define CX0       74       // x de la 1re case (après la gouttière de 64)
#define CPITCH    19       // pas horizontal des cases (case 18 + 1)
#define JX0       544      // x du journal

//==================================================================
//  MOTEUR (identique aux autres outils)
//==================================================================
string CCY[8] = {"EUR","GBP","AUD","NZD","USD","CAD","CHF","JPY"};
color  CCY_FR[8] = {C'0x2E,0x4F,0x86', C'0x55,0x3F,0x86', C'0x7A,0x5A,0x26', C'0x3D,0x6B,0x3D',
                    C'0x46,0x50,0x5E', C'0x7A,0x3E,0x35', C'0x7A,0x3D,0x5E', C'0x24,0x64,0x6C'};

struct PairInfo
  {
   string   name;
   string   sym;
   int      b;
   int      q;
   bool     exists;
   bool     refOk;
   double   ref;
   bool     hasTick;
   double   bid;
   double   pct;
   int      age;
   bool     fresh;
  };

PairInfo g_p[28];
int      g_pi[8][8];
bool     g_ready      = false;
bool     g_dataOk     = false;
int      g_validPairs = 0;
int      g_oldestAge  = 0;
bool     g_marketClosed = false;
int      g_wins[8];
double   g_avg[8];
int      g_order[8];
int      g_rankOf[8];
datetime g_refTime    = 0;

double   g_hc[28][HIST_MAX];
double   g_hAvg[8][HIST_MAX];
char     g_hRank[8][HIST_MAX];
bool     g_hOk[HIST_MAX];
datetime g_hT0   = 0;
int      g_hN    = 0;
bool     g_histReady  = false;
int      g_histLoaded = 0;
datetime g_doT[28][4];
double   g_doV[28][4];

//==================================================================
//  HISTORIQUE : étapes, fiche, journal, paires
//==================================================================
// étapes de chaque devise (rangs successifs, passages courts fondus)
#define  EPN 400
int      g_epN[8];
int      g_epR[8][EPN];       // rang 0..7
int      g_epA[8][EPN];       // 1er pas M5
int      g_epB[8][EPN];       // dernier pas M5

// fiche de comportement
double   g_sAvg[8], g_sLast[8];
int      g_sBest[8], g_sWorst[8], g_sChg[8];
double   g_sTop[8], g_sMid[8], g_sBot[8];
int      g_sPrev[8];          // rang de l'étape précédente (-1 = aucune)
int      g_sSince[8];         // minutes au rang actuel
int      g_nSlots = 0;        // pas M5 de la séance
bool     g_short = true;      // séance de moins de 2 h

// journal : derniers changements
#define  JN 8
int      g_jN = 0;
datetime g_jT[JN];
int      g_jC[JN], g_jFrom[JN], g_jTo[JN];
double   g_jCtr[JN];

// paires les plus stables
#define  PN 5
int      g_pN = 0;
int      g_pP[PN], g_pSide[PN], g_pS[PN], g_pW[PN], g_pChg[PN], g_pRet[PN], g_pCls[PN];

// carte
int      g_step = 6;          // pas M5 par case (3 = 15 min, 6 = 30 min, 12 = 1 h)
int      g_stepSel = 0;       // 0 = auto, sinon 3 / 6 / 12
int      g_ordMode = 0;       // 0 = classement actuel, 1 = rang moyen de la séance
int      g_viewOff = 0;       // décalage de la fenêtre (en cases, négatif = passé)
int      g_colStart = 0;      // indice de la 1re case affichée (0 = ouverture du jour)
int      g_nCols = 0;         // cases de la séance jusqu'à maintenant
int      g_sessMin[8];
string   g_sessName[8];
int      g_sessN = 0;

//==================================================================
//  PANNEAU
//==================================================================
string   g_prefix = "", g_suffix = "";
bool     g_collapsed = false;
bool     g_fold[3] = {false, false, false};   // carte, fiche, paires
double   g_k  = 1.0;
int      g_px = 0, g_py = 0;
int      g_H  = 616;
bool     g_drag = false, g_dragMoved = false, g_prevLeft = false;
int      g_dragDX = 0, g_dragDY = 0;
ulong    g_ignoreClickUntil = 0;
ulong    g_lastMouseMs = 0, g_lastMoveMs = 0;
long     g_lastTimerSec = 0;
int      g_tick = 0;
string   g_gv = "";
bool     g_prevScroll = true, g_prevMouseEvt = false;

#define Z_MAX 8
int  g_zN = 0;
int  g_zX[Z_MAX], g_zY[Z_MAX], g_zW[Z_MAX], g_zH[Z_MAX], g_zId[Z_MAX];
int  g_pressX = 0, g_pressY = 0;
#define Z_FOLD 10

string   g_objName[];
int      g_objRX[], g_objRY[];
bool     g_objUsed[];
bool     g_objHidden[];
CHashMap<string, int> g_objMap;
long     g_oI[];
string   g_oS[];
bool     g_dirty = false;
bool     g_dockHidden = false;   // v1.04 : caché dans l'onglet DUEL de Devises
bool     Docked();
// deux panneaux sur le même graphique (Pivots = 1, Historique = 2) : un seul est « devant »
#define ME_ID     2
#define OTHER_ID  1
#define OTHER_PFX "FAP_"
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

string   G_UP, G_DN, G_ST, G_LT, G_SQ, G_DOT, G_GRIP;

ulong NowMs() { return GetMicrosecondCount() / 1000; }


string Num(double v, int digits)
  {
   string s = DoubleToString(v, digits);
   StringReplace(s, ".", ",");
   return s;
  }

string Mins(int m)
  {
   if(m < 60)
      return IntegerToString(m) + " min";
   int h = m / 60, r = m % 60;
   return IntegerToString(h) + " h " + (r < 10 ? "0" : "") + IntegerToString(r);
  }

string AgeTxt(int s)
  {
   if(s < 120)   return IntegerToString(s) + " s";
   if(s < 7200)  return IntegerToString(s / 60) + " min";
   return IntegerToString(s / 3600) + " h";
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

datetime BeninNow() { return TimeTradeServer() - ServerOffset() + 3600; }

datetime ServerToBenin(datetime t) { return t - ServerOffset() + 3600; }

datetime AlignM5(datetime t) { return t - (t % 300); }


double SignedPct(int a, int b)
  {
   int i = g_pi[a][b];
   return (g_p[i].b == a) ? g_p[i].pct : -g_p[i].pct;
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
         g_p[n].refOk  = false;
         g_p[n].ref    = 0;
         g_p[n].hasTick = false;
         g_p[n].bid = 0;
         g_p[n].pct = 0;
         g_p[n].age = 0;
         g_p[n].fresh = false;
         g_pi[i][j] = n;
         g_pi[j][i] = n;
         n++;
        }
   for(int i = 0; i < 8; i++)
      g_pi[i][i] = 0;
  }

datetime RefTimeAt(datetime nowSrv)
  {
   if(InpRefMode == REF_COURTIER)
      return nowSrv - (datetime)((ulong)nowSrv % 86400);   // minuit serveur = ouverture du jour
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

double DayOpen(const int p, const datetime day)
  {
   for(int k = 0; k < 4; k++)
      if(g_doT[p][k] == day && g_doV[p][k] > 0)
         return g_doV[p][k];
   int sh = iBarShift(g_p[p].sym, PERIOD_D1, day, true);
   if(sh < 0)
      return 0;
   double v = iOpen(g_p[p].sym, PERIOD_D1, sh);
   if(v <= 0)
      return 0;
   int slot = (int)((day / 86400) % 4);
   g_doT[p][slot] = day;
   g_doV[p][slot] = v;
   return v;
  }

void LoadRef(int i)
  {
   if(InpRefMode == REF_COURTIER)
     {
      datetime dt = iTime(g_p[i].sym, PERIOD_D1, 0);
      double   op = iOpen(g_p[i].sym, PERIOD_D1, 0);
      if(dt <= 0 || op <= 0)
        {
         MqlRates tmp[];
         CopyRates(g_p[i].sym, PERIOD_D1, 0, 1, tmp);
         return;
        }
      if(dt != g_refTime)
         return;
      g_p[i].ref = op;
      g_p[i].refOk = true;
      return;
     }
   if(!(bool)SeriesInfoInteger(g_p[i].sym, PERIOD_M5, SERIES_SYNCHRONIZED))
     {
      MqlRates tmp[];
      CopyRates(g_p[i].sym, PERIOD_M5, 0, 1, tmp);
      return;
     }
   MqlRates r[];
   int n = CopyRates(g_p[i].sym, PERIOD_M5, g_refTime - 1, 1, r);
   if(n != 1 || r[0].time >= g_refTime || r[0].time < g_refTime - 4 * 86400 || r[0].close <= 0)
      return;
   g_p[i].ref = r[0].close;
   g_p[i].refOk = true;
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
   if(!InpInnerSwap)                       // v1.04 : même classement que Devises (x/7 puis moyenne)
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

void Compute()
  {
   datetime ref = RefTimeAt(TimeTradeServer());
   if(InpRefMode == REF_COURTIER)
     {
      datetime td1 = iTime(_Symbol, PERIOD_D1, 0);
      if(td1 > 0)
         ref = td1;
     }
   if(ref != g_refTime)
     {
      g_refTime = ref;
      for(int i = 0; i < 28; i++)
         g_p[i].refOk = false;
     }
   datetime now = TimeTradeServer();
   int nReady = 0, nFresh = 0, worstAge = 0, minAge = INT_MAX;
   for(int i = 0; i < 28; i++)
     {
      g_p[i].hasTick = false;
      g_p[i].fresh = false;
      if(!g_p[i].exists)
         continue;
      if(!g_p[i].refOk)
         LoadRef(i);
      MqlTick t;
      if(SymbolInfoTick(g_p[i].sym, t) && t.bid > 0)
        {
         g_p[i].hasTick = true;
         g_p[i].bid = t.bid;
         long age = (long)(now - t.time);
         g_p[i].age = (int)MathMax(0, age);
         if(g_p[i].refOk)
            g_p[i].pct = (t.bid / g_p[i].ref - 1.0) * 100.0;
        }
      if(!g_p[i].refOk || !g_p[i].hasTick)
         continue;
      nReady++;
      g_p[i].fresh = (g_p[i].age <= InpMaxStaleSec);
      if(g_p[i].fresh)
         nFresh++;
      if(g_p[i].age > worstAge)
         worstAge = g_p[i].age;
      if(g_p[i].age < minAge)
         minAge = g_p[i].age;
     }
   g_ready = (nReady == 28);
   g_validPairs = nReady;
   g_dataOk = (nFresh == 28);
   g_oldestAge = worstAge;
   g_marketClosed = (g_ready && minAge > 300);
   if(!g_ready)
      return;
   double pct[28];
   for(int i = 0; i < 28; i++)
      pct[i] = g_p[i].pct;
   RankFrom(pct, g_wins, g_avg, g_order);
   for(int r = 0; r < 8; r++)
      g_rankOf[g_order[r]] = r;
  }

void ComputeEntry(int g)
  {
   datetime t = g_hT0 + (datetime)g * 300;
   datetime ref = RefTimeAt(t);
   g_hOk[g] = false;
   double pct[28];
   int rg = (int)((ref - g_hT0) / 300) - 1;
   for(int p = 0; p < 28; p++)
     {
      double rc = 0;
      if(InpRefMode == REF_COURTIER)
         rc = DayOpen(p, ref);
      if(rc <= 0)
        {
         if(rg < 0 || rg >= g_hN)
            return;
         rc = g_hc[p][rg];
        }
      double c = g_hc[p][g];
      if(rc <= 0 || c <= 0)
         return;
      pct[p] = (c / rc - 1.0) * 100.0;
     }
   int w[8], ord[8];
   double av[8];
   RankFrom(pct, w, av, ord);
   for(int r = 0; r < 8; r++)
     {
      g_hAvg[ord[r]][g] = av[ord[r]];
      g_hRank[ord[r]][g] = (char)r;
     }
   g_hOk[g] = true;
  }

void BuildHistory()
  {
   datetime tc = AlignM5(TimeTradeServer());
   datetime t0 = RefTimeAt(RefTimeAt(tc) - 3600) - 600;   // depuis la veille
   int n = (int)((tc - t0) / 300) + 1;
   if(n > HIST_MAX)
     {
      t0 += (datetime)(n - HIST_MAX) * 300;
      n = HIST_MAX;
     }
   g_hT0 = t0;
   g_hN = n;
   int loaded = 0;
   for(int p = 0; p < 28; p++)
     {
      if(!g_p[p].exists)
         continue;
      if(!(bool)SeriesInfoInteger(g_p[p].sym, PERIOD_M5, SERIES_SYNCHRONIZED))
        {
         MqlRates tmp[];
         CopyRates(g_p[p].sym, PERIOD_M5, 0, 1, tmp);
         continue;
        }
      MqlRates r[];
      int nr = CopyRates(g_p[p].sym, PERIOD_M5, t0 - 4 * 86400, tc + 1, r);
      if(nr <= 0)
         continue;
      double last = 0;
      int j = 0;
      for(int g = 0; g < n; g++)
        {
         datetime t = t0 + (datetime)g * 300;
         while(j < nr && r[j].time <= t)
           {
            last = r[j].close;
            j++;
           }
         g_hc[p][g] = last;
        }
      loaded++;
     }
   g_histLoaded = loaded;
   if(loaded < 28)
      return;
   for(int g = 0; g < n; g++)
      ComputeEntry(g);
   g_histReady = true;
  }

void ShiftHistory()
  {
   int k = 288;
   for(int p = 0; p < 28; p++)
      for(int g = 0; g < g_hN - k; g++)
         g_hc[p][g] = g_hc[p][g + k];
   for(int c = 0; c < 8; c++)
      for(int g = 0; g < g_hN - k; g++)
        {
         g_hAvg[c][g] = g_hAvg[c][g + k];
         g_hRank[c][g] = g_hRank[c][g + k];
        }
   for(int g = 0; g < g_hN - k; g++)
      g_hOk[g] = g_hOk[g + k];
   g_hT0 += (datetime)k * 300;
   g_hN -= k;
  }

int CountChanges(const int &seq[], const int n)
  {
   int i0 = 0;
   while(i0 < n && seq[i0] < 0)
      i0++;
   if(i0 >= n)
      return 0;
   int conf = seq[i0], ch = 0;
   for(int i = i0 + 1; i < n; i++)
     {
      if(seq[i] < 0 || seq[i - 1] < 0)
         continue;
      if(seq[i] == seq[i - 1] && seq[i] != conf)
        {
         ch++;
         conf = seq[i];
        }
     }
   return ch;
  }

int S(const double px) { return (int)MathRound(px * g_k); }

int F(const double pt) { return (int)MathMax(5, MathRound(pt * InpPanelScale / 100.0)); }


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

void HLine(const string id, const int x, const int y, const int w, const color c)
  {
   Rect(id, x, y, w, 1, c, c);
  }

void Text(const string id, const int x, const int y, string txt, const color c, const string font,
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
   g_py = bottom ? ch - S(g_collapsed ? 44 : g_H) - m : m;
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
   if(g_dockHidden)                        // v1.04 : caché derrière l'onglet DUEL de Devises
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
      bool onButtons = (dx >= PW - 80);
      if(inHeader && !onButtons && !Docked())   // v1.04 : dans l'onglet de Devises, c'est Devises qui se déplace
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


//==================================================================
//  HISTORIQUE M5 (mise à jour incrémentale)
//==================================================================
void UpdateHistory()
  {
   if(!g_histReady)
     {
      BuildHistory();
      return;
     }
   datetime tc = AlignM5(TimeTradeServer());
   while(g_hT0 + (datetime)(g_hN - 1) * 300 < tc)
     {
      if(g_hN >= HIST_MAX)
         ShiftHistory();
      int g = g_hN;
      g_hN++;
      datetime t = g_hT0 + (datetime)g * 300;
      if(g >= 1)
        {
         datetime tp = t - 300;
         for(int p = 0; p < 28; p++)
           {
            MqlRates rp[];
            if(CopyRates(g_p[p].sym, PERIOD_M5, tp, 1, rp) == 1 && rp[0].close > 0 && rp[0].time == tp)
               g_hc[p][g - 1] = rp[0].close;
           }
         ComputeEntry(g - 1);
        }
      for(int p = 0; p < 28; p++)
        {
         MqlRates r[];
         int nr = CopyRates(g_p[p].sym, PERIOD_M5, t, 1, r);
         g_hc[p][g] = (nr == 1 && r[0].close > 0) ? r[0].close : g_hc[p][g - 1];
        }
      ComputeEntry(g);
     }
   int g = g_hN - 1;
   for(int p = 0; p < 28; p++)
      if(g_p[p].hasTick && g_p[p].bid > 0)
         g_hc[p][g] = g_p[p].bid;
   ComputeEntry(g);
  }

// Premier pas M5 de la journée de calcul en cours
int TodaySlot()
  {
   if(g_hN <= 0)
      return 0;
   int s = (int)((g_refTime - g_hT0 + 299) / 300);
   return (s < 0) ? 0 : s;
  }

void ParseSessions()
  {
   g_sessN = 0;
   string parts[];
   int n = StringSplit(InpSessions, ';', parts);
   for(int i = 0; i < n && g_sessN < 8; i++)
     {
      string t = parts[i];
      StringTrimLeft(t);
      StringTrimRight(t);
      int sp = StringFind(t, " ");
      string hm = (sp > 0) ? StringSubstr(t, 0, sp) : t;
      string nm = (sp > 0) ? StringSubstr(t, sp + 1) : "";
      string h2[];
      if(StringSplit(hm, ':', h2) != 2)
         continue;
      g_sessMin[g_sessN] = (int)StringToInteger(h2[0]) * 60 + (int)StringToInteger(h2[1]);
      g_sessName[g_sessN] = nm;
      g_sessN++;
     }
  }

string Dur(const int m)
  {
   if(m < 60)
      return IntegerToString(m) + " min";
   int h = m / 60, r = m % 60;
   return IntegerToString(h) + " h " + (r < 10 ? "0" : "") + IntegerToString(r);
  }

int Camp(const int rk) { return (rk <= 1) ? 0 : (rk >= 6 ? 2 : 1); }

//==================================================================
//  CALCULS DE L'HISTORIQUE
//==================================================================
void ComputeEpisodes(const int s0, const int gN)
  {
   int minSlots = (int)MathMax(1, InpMinStintMin / 5);
   for(int c = 0; c < 8; c++)
     {
      g_epN[c] = 0;
      // suites brutes, fusionnées à la volée
      int rr[], ra[], rb[];
      int nr = 0;
      for(int s = s0; s <= gN; s++)
        {
         if(s < 0 || !g_hOk[s])
            continue;
         int rk = (int)g_hRank[c][s];
         if(nr > 0 && rr[nr - 1] == rk)
           {
            rb[nr - 1] = s;
            continue;
           }
         nr++;
         ArrayResize(rr, nr, 64);
         ArrayResize(ra, nr, 64);
         ArrayResize(rb, nr, 64);
         rr[nr - 1] = rk;
         ra[nr - 1] = s;
         rb[nr - 1] = s;
        }
      for(int i = 0; i < nr; i++)
        {
         int len = rb[i] - ra[i] + 1;
         bool last = (i == nr - 1);
         int k = g_epN[c];
         if(k > 0 && ((!last && len < minSlots) || g_epR[c][k - 1] == rr[i]))
           {
            g_epB[c][k - 1] = rb[i];
            continue;
           }
         if(k >= EPN)
            break;
         g_epR[c][k] = rr[i];
         g_epA[c][k] = ra[i];
         g_epB[c][k] = rb[i];
         g_epN[c]++;
        }
     }
  }

void ComputeHist()
  {
   g_jN = 0;
   g_pN = 0;
   g_nSlots = 0;
   g_short = true;
   if(!g_histReady || !g_ready || g_hN < 2)
      return;
   int s0 = TodaySlot(), gN = g_hN - 1;
   int n = gN - s0 + 1;
   if(n <= 0)
      return;
   g_nSlots = n;
   g_short = (n < 24);
   ComputeEpisodes(s0, gN);
   datetime now = TimeTradeServer();

   // fiche de comportement
   int hourFrom = (int)MathMax(s0, gN - 11);
   for(int c = 0; c < 8; c++)
     {
      int ok = 0, top = 0, mid = 0, bot = 0, okH = 0, best = 7, worst = 0;
      double sum = 0, sumH = 0;
      for(int s = s0; s <= gN; s++)
        {
         if(!g_hOk[s])
            continue;
         int rk = (int)g_hRank[c][s];
         ok++;
         sum += rk + 1;
         if(rk < best)  best = rk;
         if(rk > worst) worst = rk;
         int cp = Camp(rk);
         if(cp == 0) top++;
         else if(cp == 1) mid++;
         else bot++;
         if(s >= hourFrom)
           {
            okH++;
            sumH += rk + 1;
           }
        }
      g_sAvg[c]  = (ok > 0) ? sum / ok : 0;
      g_sLast[c] = (okH > 0) ? sumH / okH : g_sAvg[c];
      g_sTop[c]  = (ok > 0) ? 100.0 * top / ok : 0;
      g_sMid[c]  = (ok > 0) ? 100.0 * mid / ok : 0;
      g_sBot[c]  = (ok > 0) ? 100.0 * bot / ok : 0;
      g_sBest[c] = best;
      g_sWorst[c] = worst;
      int ne = g_epN[c];
      g_sChg[c] = (ne > 0) ? ne - 1 : 0;
      g_sPrev[c] = (ne >= 2) ? g_epR[c][ne - 2] : -1;
      g_sSince[c] = (ne > 0) ? (int)MathMax(0, (now - (g_hT0 + (datetime)g_epA[c][ne - 1] * 300)) / 60) : 0;
     }

   // journal : début de chaque étape = un changement ; les 8 plus récents
   for(int c = 0; c < 8; c++)
      for(int e = 1; e < g_epN[c]; e++)
        {
         int s = g_epA[c][e];
         datetime t = g_hT0 + (datetime)s * 300;
         // insertion triée (plus récent en premier)
         int pos = g_jN;
         while(pos > 0 && g_jT[pos - 1] < t)
            pos--;
         if(pos >= JN)
            continue;
         int last = (int)MathMin(g_jN, JN - 1);
         for(int q = last; q > pos; q--)
           {
            g_jT[q] = g_jT[q - 1];
            g_jC[q] = g_jC[q - 1];
            g_jFrom[q] = g_jFrom[q - 1];
            g_jTo[q] = g_jTo[q - 1];
            g_jCtr[q] = g_jCtr[q - 1];
           }
         g_jT[pos] = t;
         g_jC[pos] = c;
         g_jFrom[pos] = g_epR[c][e - 1];
         g_jTo[pos] = g_epR[c][e];
         int fs = -1, fw = -1;
         for(int k = 0; k < 8; k++)
           {
            if(g_hRank[k][s] == 0) fs = k;
            if(g_hRank[k][s] == 7) fw = k;
           }
         g_jCtr[pos] = (fs >= 0 && fw >= 0) ? g_hAvg[fs][s] - g_hAvg[fw][s] : 0;
         if(g_jN < JN)
            g_jN++;
        }

   // paires les plus stables
   double score[28];
   int cls[28], ret[28], chg[28], side[28], ps[28], pw[28];
   for(int p = 0; p < 28; p++)
     {
      int a = g_p[p].b, b = g_p[p].q;
      int st = (g_sAvg[a] <= g_sAvg[b]) ? a : b;
      int wk = (st == a) ? b : a;
      ps[p] = st;
      pw[p] = wk;
      side[p] = (st == a) ? 1 : -1;
      chg[p] = g_sChg[a] + g_sChg[b];
      // retours à l'ouverture : changements de signe de la paire depuis la référence (filtrés)
      double rc = (InpRefMode == REF_COURTIER) ? DayOpen(p, g_refTime) : ((s0 >= 1) ? g_hc[p][s0 - 1] : 0);
      int seq[];
      ArrayResize(seq, n);
      for(int i = 0; i < n; i++)
        {
         double c = g_hc[p][s0 + i];
         seq[i] = (rc <= 0 || c <= 0 || c == rc) ? -1 : (c > rc ? 1 : 0);
        }
      ret[p] = CountChanges(seq, n);
      double top = g_sTop[st], bot = g_sBot[wk];
      if(top >= InpCampPct && bot >= InpCampPct && ret[p] <= 1)
         cls[p] = 0;
      else if(ret[p] >= 2 || chg[p] >= InpChgInstable)
         cls[p] = 2;
      else
         cls[p] = 1;
      score[p] = top + bot - 8.0 * chg[p] - 12.0 * ret[p];
     }
   bool used[28];
   for(int p = 0; p < 28; p++)
      used[p] = false;
   for(int k = 0; k < PN; k++)
     {
      int bp = -1;
      for(int p = 0; p < 28; p++)
         if(!used[p] && (bp < 0 || score[p] > score[bp]))
            bp = p;
      if(bp < 0)
         break;
      used[bp] = true;
      g_pP[k] = bp;
      g_pSide[k] = side[bp];
      g_pS[k] = ps[bp];
      g_pW[k] = pw[bp];
      g_pChg[k] = chg[bp];
      g_pRet[k] = ret[bp];
      g_pCls[k] = cls[bp];
      g_pN++;
     }

   // carte : pas et fenêtre
   if(g_stepSel > 0)
      g_step = g_stepSel;
   else
     {
      g_step = 3;
      while((n + g_step - 1) / g_step > VIS && g_step < 24)
         g_step = (g_step == 3) ? 6 : (g_step == 6 ? 12 : 24);
     }
   g_nCols = (n + g_step - 1) / g_step;
   int base = (g_nCols <= VIS) ? 0 : g_nCols - VIS;    // par défaut : départ 23h si tout tient, sinon les plus récentes
   int minStart = -(s0 / g_step);                       // on peut remonter dans la séance précédente
   g_colStart = (int)MathMax(minStart, MathMin(base, base + g_viewOff));
   g_viewOff = g_colStart - base;
  }

// Rang (0..7) de la devise c à la fin de la case j (indice absolu), -1 si vide
int CellRank(const int c, const int col)
  {
   int s0 = TodaySlot(), gN = g_hN - 1;
   int sA = s0 + col * g_step;
   int sB = (int)MathMin(gN, sA + g_step - 1);
   if(sA > gN || sB < 0)
      return -1;
   for(int s = sB; s >= MathMax(0, sA); s--)
      if(g_hOk[s])
         return (int)g_hRank[c][s];
   return -1;
  }

//==================================================================
//  PANNEAU : dessin
//==================================================================
void RankColors(const int rk, color &bg, color &fg)
  {
   bg = C_HEAD;
   fg = C_T4;
   if(rk == 0)      { bg = C_BULL;    fg = C_INK; }
   else if(rk == 1) { bg = C_BULL_BD; fg = C_T1;  }
   else if(rk == 6) { bg = C_BEAR_BD; fg = C_T1;  }
   else if(rk == 7) { bg = C_BEAR;    fg = C_INK; }
   else if(rk >= 2) { bg = C_ROWLN;   fg = C_T2;  }
  }

void Tog(const string id, const int x, const int y, const int w, const string txt, const bool on, const bool warn = false)
  {
   color bg = on ? C_HEAD_DRAG : C_HEAD, fg = on ? C_T1 : C_T2, bd = on ? C_T2 : C_CTL;
   if(warn)
     {
      bg = C_WARN_BG;
      fg = C_WARN;
      bd = C_WARN;
     }
   Btn(id, x, y, w, 20, txt, bg, fg, bd, on ? FONT_BOLD : FONT_TXT, 7);
  }

int SectionTitle(const string id, const int x0, const int y, const int idx, const string title, const string sub)
  {
   string mk = (idx >= 0 && g_fold[idx]) ? G_ST : G_DN;
   Text(id + "_mk", x0, y + 5, mk, C_T3, FONT_SYM, 6);
   Text(id + "_t", x0 + 11, y + 3, title, C_T3, FONT_BOLD, 7);
   int x = x0 + 11 + TW(title, FONT_BOLD, 7) + 8;
   if(sub != "")
     {
      Text(id + "_s", x, y + 3, sub, C_T3, FONT_TXT, 7);
      x += TW(sub, FONT_TXT, 7) + 6;
     }
   if(idx >= 0)
      ZoneAdd(Z_FOLD + idx, x0, y, 220, 18);
   return x;
  }

// rangées de l'ordre choisi (classement actuel ou rang moyen de la séance)
void RowOrder(int &ord[])
  {
   for(int r = 0; r < 8; r++)
      ord[r] = g_ready ? g_order[r] : r;
   if(g_ordMode == 1 && g_nSlots > 0)
      for(int i = 0; i < 7; i++)
         for(int j = 0; j < 7 - i; j++)
            if(g_sAvg[ord[j + 1]] < g_sAvg[ord[j]])
              {
               int t = ord[j];
               ord[j] = ord[j + 1];
               ord[j + 1] = t;
              }
  }

string BeninHM(const datetime srv)
  {
   return TimeToString(ServerToBenin(srv), TIME_MINUTES);
  }

void DrawPanel()
  {
   if(!InpShowPanel)
      return;
   BeginPass();
   g_zN = 0;
   bool full = !g_collapsed;
   bool load = (!g_histReady || !g_ready || g_nSlots <= 0);
   color frame  = g_drag ? C_FRAME_DRAG : C_CTL;
   color headBg = g_drag ? C_HEAD_DRAG : C_HEAD;
   int s0 = TodaySlot();
   bool past = (!load && g_viewOff < 0);

   Rect("bg", 0, 0, PW, full ? g_H : 46, C_BG, frame);

   //--- 1. EN-TÊTE : 44 px
   Rect("hd", 1, 1, PW - 2, 43, headBg, headBg);
   HLine("hdl", 1, 44, PW - 2, C_LINE);
   Text("grip", XL, 5, G_GRIP, g_drag ? C_T1 : C_T3, FONT_SYM, 8);
   Text("title", XL + 13, 6, "FOREXAVERAGE HISTORIQUE DES RANGS", C_T1, FONT_BOLD, 8);
   Btn("bmaj", 684, 5, 20, 18, "M", C_BG, C_T2, C_CTL, FONT_BOLD, 7);
   Btn("bcol", 707, 5, 20, 18, g_collapsed ? "+" : "-", C_BG, C_T2, C_CTL, FONT_BOLD, 7);
   Btn("brst", 730, 5, 20, 18, "R", C_BG, C_T2, C_CTL, FONT_BOLD, 7);
   string sub;
   color subC = C_T3;
   if(!g_histReady || !g_ready)
     {
      sub = "réf. ouv. courtier " + BeninHM(g_refTime) + " " + G_DOT + " chargement " +
            IntegerToString(g_histReady ? g_validPairs : g_histLoaded) + "/28 paires " + G_DOT + " M5 depuis l'ouverture";
      subC = C_WARN;
     }
   else
     {
      sub = (InpRefMode == REF_COURTIER ? "réf. ouv. courtier " : "réf. ") + BeninHM(g_refTime) + " " + G_DOT + " " +
            TimeToString(BeninNow(), TIME_MINUTES) + " Bénin " + G_DOT + " séance de " + Dur(g_nSlots * 5) + " " + G_DOT +
            " à jour " + AgeTxt(g_oldestAge);
      if(past)
        {
         sub += " " + G_DOT + " VUE PASSÉE";
         subC = C_WARN;
        }
     }
   Text("sub", XL, 27, Fit(sub, FONT_TXT, 7, XR - XL), subC, FONT_TXT, 7);
   if(!full)
     {
      g_H = 46;
      EndPass();
      if(g_dirty)
         ChartRedraw();
      g_dirty = false;
      return;
     }
   int y = 45;

   //--- 2. RÉGLAGES : 28 px
   Text("rgp", XL, y + 7, "PAS", C_T3, FONT_BOLD, 6);
   int stepNow = (g_stepSel > 0) ? g_stepSel : 0;
   Tog("tp0", 34, y + 4, 36, "auto", stepNow == 0);
   Tog("tp3", 72, y + 4, 46, "15 min", stepNow == 3);
   Tog("tp6", 120, y + 4, 46, "30 min", stepNow == 6);
   Tog("tp12", 168, y + 4, 34, "1 h", stepNow == 12);
   Text("rgo", 216, y + 7, "ORDRE", C_T3, FONT_BOLD, 6);
   Tog("to0", 256, y + 4, 104, "classement actuel", g_ordMode == 0);
   Tog("to1", 362, y + 4, 132, "rang moyen de la séance", g_ordMode == 1);
   Tog("tvl", 630, y + 4, 22, G_LT, past, past);
   Tog("tvr", 654, y + 4, 22, G_ST, false);
   Tog("tvn", 678, y + 4, 72, "maintenant", g_viewOff == 0);
   HLine("rgl", 1, y + 27, PW - 2, C_LINE);
   y += 28 + 6;

   int ord[8];
   RowOrder(ord);

   //--- 3. CARTE DES RANGS (gauche) + DERNIERS CHANGEMENTS (droite) : 18 + 170 px
   SectionTitle("ct", XL, y, 0, "CARTE DES RANGS", "");
   // légende
   int lx = 150;
   string lg[5] = {"#1", "#2", "#3-6", "#7", "#8"};
   int lr[5] = {0, 1, 3, 6, 7};
   for(int i = 0; i < 5; i++)
     {
      color lb, lf;
      RankColors(lr[i], lb, lf);
      Rect("lg" + IntegerToString(i), lx, y + 4, 12, 10, lb, lb);
      Text("lgt" + IntegerToString(i), lx + 15, y + 3, lg[i], C_T3, FONT_TXT, 6);
      lx += 15 + TW(lg[i], FONT_TXT, 6) + 8;
     }
   Rect("lgb", lx, y + 3, 2, 12, C_T1, C_T1);
   Text("lgbt", lx + 6, y + 3, "bascule de camp", C_T3, FONT_TXT, 6);
   SectionTitle("jt", JX0, y, -1, "DERNIERS CHANGEMENTS", "");
   y += 18;
   if(!g_fold[0])
     {
      int ay = y;           // ligne des séances (12) puis des heures (14)
      int gy = y + 26;      // 1re rangée
      int leftCases = load ? 0 : (int)MathMax(0, g_colStart);   // cases de la séance cachées à gauche
      Text("axl", XL, ay + 13, (!load && leftCases > 0) ? G_LT + " " + IntegerToString(leftCases) + " cases" : " ",
           C_WARN, FONT_TXT, 6);
      int gN = g_hN - 1;
      for(int j = 0; j < VIS; j++)
        {
         int col = g_colStart + j;
         int x = CX0 + j * CPITCH;
         string jj = IntegerToString(j);
         datetime tA = g_hT0 + (datetime)(s0 + col * g_step) * 300;
         string hl = " ", sl = " ";
         bool sessLine = false;
         if(!load && s0 + col * g_step <= gN && s0 + col * g_step >= 0)
           {
            MqlDateTime d;
            TimeToStruct(ServerToBenin(tA), d);
            int mm = d.hour * 60 + d.min;
            if(d.min == 0 && (g_step < 12 || d.hour % 2 == 1))
               hl = (d.hour < 10 ? "0" : "") + IntegerToString(d.hour) + ":00";
            for(int q = 0; q < g_sessN; q++)
               if(g_sessMin[q] >= mm && g_sessMin[q] < mm + g_step * 5)
                 {
                  sl = g_sessName[q];
                  sessLine = true;
                 }
           }
         Text("ah" + jj, x, ay + 13, hl, C_T2, FONT_NUM, 6);
         Text("as" + jj, x + 2, ay, sl, C_T3, FONT_TXT, 6);
         if(sessLine)
            Rect("asl" + jj, x - 1, ay + 12, 1, 14 + 8 * 18, C_T3, C_T3);
        }
      for(int r = 0; r < 8; r++)
        {
         int ry = gy + r * 18;
         string k = "r" + IntegerToString(r);
         int c = ord[r];
         Rect(k + "pz", XL, ry + 1, 10, 14, load ? C_HEAD : CCY_FR[c], load ? C_HEAD : CCY_FR[c]);
         Text(k + "cd", XL + 14, ry + 1, load ? "-" : CCY[c], load ? C_T4 : C_T1, FONT_BOLD, 7);
         int rn = load ? -1 : g_rankOf[c];
         color rc = C_T2;
         if(rn >= 0 && rn <= 1) rc = C_BULL;
         if(rn >= 6) rc = C_BEAR;
         Text(k + "rn", CX0 - 4, ry + 1, rn >= 0 ? "#" + IntegerToString(rn + 1) : " ", rc, FONT_NUMB, 7, ANCHOR_RIGHT_UPPER);
         int prevCamp = -1;
         for(int j = 0; j < VIS; j++)
           {
            int col = g_colStart + j;
            int x = CX0 + j * CPITCH;
            string id = k + "_" + IntegerToString(j);
            int rk = load ? -1 : CellRank(c, col);
            color bg, fg;
            RankColors(rk, bg, fg);
            bool cur = (!load && rk >= 0 && s0 + col * g_step <= gN && s0 + (col + 1) * g_step > gN);
            Rect(id + "b", x, ry + 1, 18, 16, bg, cur ? C_T1 : bg);
            Text(id + "t", x + 9, ry + 2, rk >= 0 ? IntegerToString(rk + 1) : (load ? G_DOT : " "), fg, FONT_NUMB, 7, ANCHOR_UPPER);
            // bascule de camp tenue (la case suivante reste dans le nouveau camp)
            bool mk = false;
            if(rk >= 0 && prevCamp >= 0 && Camp(rk) != prevCamp)
              {
               int nx = CellRank(c, col + 1);
               mk = (nx < 0 || Camp(nx) == Camp(rk));
              }
            Rect(id + "m", x, ry + 1, 2, 16, mk ? C_T1 : bg, mk ? C_T1 : bg);
            if(rk >= 0)
               prevCamp = Camp(rk);
           }
        }
      // journal
      Text("jh1", JX0, ay + 13, "heure", C_T3, FONT_TXT, 6);
      Text("jh2", JX0 + 36, ay + 13, "dev.", C_T3, FONT_TXT, 6);
      Text("jh3", JX0 + 66, ay + 13, "mouvement", C_T3, FONT_TXT, 6);
      Text("jh4", XR, ay + 13, "contraste", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      for(int i = 0; i < JN; i++)
        {
         int ry = gy + i * 18;
         string k = "j" + IntegerToString(i);
         HLine(k + "l", JX0, ry, XR - JX0, C_ROWLN);
         if(load || i >= g_jN)
           {
            Text(k + "a", JX0, ry + 2, (i == 0 && !load) ? "aucun changement" : " ", C_T3, FONT_TXT, 6);
            Text(k + "b", JX0 + 36, ry + 2, " ", C_T3, FONT_TXT, 6);
            Text(k + "c", JX0 + 66, ry + 3, " ", C_T3, FONT_SYM, 5);
            Text(k + "d", JX0 + 76, ry + 2, " ", C_T3, FONT_NUM, 6);
            Text(k + "e", XR, ry + 2, " ", C_T3, FONT_NUM, 6, ANCHOR_RIGHT_UPPER);
            continue;
           }
         bool up = (g_jTo[i] < g_jFrom[i]);
         bool util = (g_jFrom[i] <= 1 || g_jFrom[i] >= 6 || g_jTo[i] <= 1 || g_jTo[i] >= 6);
         color mc = up ? C_BULL : C_BEAR;
         string mf = util ? FONT_NUMB : FONT_NUM;
         Text(k + "a", JX0, ry + 2, BeninHM(g_jT[i]), C_T2, FONT_NUM, 6);
         Text(k + "b", JX0 + 36, ry + 2, CCY[g_jC[i]], C_T1, util ? FONT_BOLD : FONT_TXT, 6);
         Text(k + "c", JX0 + 66, ry + 3, up ? G_UP : G_DN, mc, FONT_SYM, 5);
         Text(k + "d", JX0 + 76, ry + 2, "#" + IntegerToString(g_jFrom[i] + 1) + " vers #" + IntegerToString(g_jTo[i] + 1), mc, mf, 6);
         Text(k + "e", XR, ry + 2, Num(g_jCtr[i], 2) + " %", C_T2, FONT_NUM, 6, ANCHOR_RIGHT_UPPER);
        }
      y += 170 + 8;
     }
   else
      y += 8;

   //--- 4. FICHE DE COMPORTEMENT : 18 + 162 px
   int fx = SectionTitle("fc", XL, y, 1, "FICHE DE COMPORTEMENT",
                         "depuis " + BeninHM(g_refTime) + " " + G_DOT + " vraies fortes / faibles = " +
                         IntegerToString(InpCampPct) + " % du temps dans le camp");
   Text("fcw", fx, y + 3, (!load && g_short) ? "SÉANCE TROP COURTE (min. 2 h)" : " ", C_WARN, FONT_BOLD, 6);
   y += 18;
   if(!g_fold[1])
     {
      // bords droits des colonnes : 72 48 44 60 52 64 60 60 60 52 168
      int e1 = 82, e2 = 130, e3 = 174, e4 = 234, e5 = 286, e6 = 350, e7 = 410, e8 = 470, e9 = 530, e10 = 582;
      HLine("fhl", XL, y + 17, XR - XL, C_LINE);
      Text("fh1", XL, y + 3, "Devise", C_T3, FONT_TXT, 6);
      Text("fh2", e2 - 6, y + 3, "Actuel", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh3", e3 - 6, y + 3, "Avant", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh4", e4 - 6, y + 3, "Depuis", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh5", e5 - 6, y + 3, "Moyen", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh6", e6 - 6, y + 3, "Meil./pire", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh7", e7 - 6, y + 3, "% haut", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh8", e8 - 6, y + 3, "% milieu", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh9", e9 - 6, y + 3, "% bas", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh10", e10 - 6, y + 3, "Chg", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("fh11", e10 + 8, y + 3, "Dernière heure", C_T3, FONT_TXT, 6);
      for(int r = 0; r < 8; r++)
        {
         int ry = y + 18 + r * 18;
         string k = "f" + IntegerToString(r);
         int c = ord[r];
         color rbg = C_BG;
         if(!load && g_sTop[c] >= InpCampPct) rbg = C_BULL_BG;
         if(!load && g_sBot[c] >= InpCampPct) rbg = C_BEAR2_BG;
         Rect(k + "bg", XL, ry, XR - XL, 17, rbg, rbg);
         HLine(k + "l", XL, ry + 17, XR - XL, C_ROWLN);
         Rect(k + "pz", XL + 2, ry + 5, 8, 8, load ? C_HEAD : CCY_FR[c], load ? C_HEAD : CCY_FR[c]);
         Text(k + "a", XL + 14, ry + 2, load ? "-" : CCY[c], load ? C_T4 : C_T1, FONT_BOLD, 7);
         if(load)
           {
            for(int q = 0; q < 10; q++)
               Text(k + "z" + IntegerToString(q), (q == 9) ? e10 + 8 : 130 + q * 50, ry + 2, " ", C_T3, FONT_NUM, 7);
            continue;
           }
         int rn = g_rankOf[c];
         color rc = (rn <= 1) ? C_BULL : (rn >= 6 ? C_BEAR : C_T1);
         Text(k + "z0", e2 - 6, ry + 2, IntegerToString(rn + 1), rc, FONT_NUMB, 7, ANCHOR_RIGHT_UPPER);
         Text(k + "z1", e3 - 6, ry + 2, g_sPrev[c] >= 0 ? "#" + IntegerToString(g_sPrev[c] + 1) : G_DOT, C_T2, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         Text(k + "z2", e4 - 6, ry + 2, Dur(g_sSince[c]), C_T1, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         Text(k + "z3", e5 - 6, ry + 2, Num(g_sAvg[c], 1), C_T1, FONT_NUMB, 7, ANCHOR_RIGHT_UPPER);
         Text(k + "z4", e6 - 6, ry + 2, IntegerToString(g_sBest[c] + 1) + " / " + IntegerToString(g_sWorst[c] + 1), C_T2, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         bool vt = (g_sTop[c] >= InpCampPct), vb = (g_sBot[c] >= InpCampPct);
         Text(k + "z5", e7 - 6, ry + 2, Num(g_sTop[c], 0) + " %", vt ? C_BULL : C_T2, vt ? FONT_NUMB : FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         Text(k + "z6", e8 - 6, ry + 2, Num(g_sMid[c], 0) + " %", C_T2, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         Text(k + "z7", e9 - 6, ry + 2, Num(g_sBot[c], 0) + " %", vb ? C_BEAR : C_T2, vb ? FONT_NUMB : FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         Text(k + "z8", e10 - 6, ry + 2, IntegerToString(g_sChg[c]), g_sChg[c] >= 5 ? C_WARN : C_T1, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         double d = g_sLast[c] - g_sAvg[c];
         string lt = G_ST + " tient";
         color lc = C_T2;
         if(d < -0.6) { lt = G_UP + " monte"; lc = C_BULL; }
         if(d > 0.6)  { lt = G_DN + (g_sAvg[c] <= 3.5 ? " s'essouffle" : " s'enfonce"); lc = C_BEAR; }
         Text(k + "z9", e10 + 8, ry + 2, lt, lc, FONT_SYM, 7);
        }
      y += 162 + 8;
     }
   else
      y += 8;

   //--- 5. PAIRES LES PLUS STABLES : 18 + 108 px
   SectionTitle("pp", XL, y, 2, "PAIRES LES PLUS STABLES", "28 paires classées " + G_DOT + " 5 premières");
   y += 18;
   if(!g_fold[2])
     {
      // colonnes : 72 60 96 96 84 84 248
      int p1 = 82, p2 = 142, p3 = 238, p4 = 334, p5 = 418, p6 = 502;
      HLine("phl", XL, y + 17, XR - XL, C_LINE);
      Text("ph1", XL, y + 3, "Paire", C_T3, FONT_TXT, 6);
      Text("ph2", p1 + 6, y + 3, "Sens", C_T3, FONT_TXT, 6);
      Text("ph3", p2 + 6, y + 3, "Forte : % haut", C_T3, FONT_TXT, 6);
      Text("ph4", p3 + 6, y + 3, "Faible : % bas", C_T3, FONT_TXT, 6);
      Text("ph5", p5 - 6, y + 3, "Chg cumulés", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("ph6", p6 - 6, y + 3, "Retours ouv.", C_T3, FONT_TXT, 6, ANCHOR_RIGHT_UPPER);
      Text("ph7", p6 + 8, y + 3, "Classe", C_T3, FONT_TXT, 6);
      string clsT[3] = {"stable et directionnelle", "stable mais plate", "instable"};
      string clsL[3] = {"A", "B", "C"};
      for(int k = 0; k < PN; k++)
        {
         int ry = y + 18 + k * 18;
         string id = "p" + IntegerToString(k);
         bool has = (!load && k < g_pN);
         int cl = has ? g_pCls[k] : 1;
         color rbg = (has && cl == 0) ? C_BULL_BG : ((has && cl == 2) ? C_BEAR_BG : C_BG);
         Rect(id + "bg", XL, ry, XR - XL, 17, rbg, rbg);
         HLine(id + "l", XL, ry + 17, XR - XL, C_ROWLN);
         if(!has)
           {
            Text(id + "a", XL, ry + 2, "-", C_T4, FONT_NUM, 7);
            continue;
           }
         int p = g_pP[k];
         bool buy = (g_pSide[k] > 0);
         Text(id + "a", XL, ry + 2, g_p[p].name, C_T1, FONT_NUMB, 7);
         Rect(id + "sb", p1 + 6, ry + 2, 44, 14, buy ? C_BULL_BG : C_BEAR_BG, buy ? C_BULL_BD : C_BEAR_BD);
         Text(id + "st", p1 + 28, ry + 3, buy ? "ACHAT" : "VENTE", buy ? C_BULL : C_BEAR, FONT_BOLD, 6, ANCHOR_UPPER);
         int sc = g_pS[k], wc = g_pW[k];
         Text(id + "fs", p2 + 6, ry + 2, CCY[sc] + " " + Num(g_sTop[sc], 0) + " %", g_sTop[sc] >= InpCampPct ? C_BULL : C_T2, FONT_NUM, 7);
         Text(id + "fw", p3 + 6, ry + 2, CCY[wc] + " " + Num(g_sBot[wc], 0) + " %", g_sBot[wc] >= InpCampPct ? C_BEAR : C_T2, FONT_NUM, 7);
         Text(id + "ch", p5 - 6, ry + 2, IntegerToString(g_pChg[k]), g_pChg[k] >= InpChgInstable ? C_WARN : C_T1, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         Text(id + "rt", p6 - 6, ry + 2, IntegerToString(g_pRet[k]), g_pRet[k] >= 2 ? C_BEAR : C_T1, FONT_NUM, 7, ANCHOR_RIGHT_UPPER);
         color cb = (cl == 0) ? C_BULL : (cl == 2 ? C_BEAR : C_CTL);
         color cf = (cl == 1) ? C_T1 : C_INK;
         Rect(id + "cb", p6 + 8, ry + 2, 16, 14, cb, cb);
         Text(id + "cl", p6 + 16, ry + 3, clsL[cl], cf, FONT_BOLD, 6, ANCHOR_UPPER);
         Text(id + "ct", p6 + 30, ry + 2, clsT[cl], cl == 0 ? C_BULL : (cl == 2 ? C_BEAR : C_T2), FONT_TXT, 7);
        }
      y += 108 + 6;
     }
   else
      y += 6;

   //--- 6. PIED : 20 px
   HLine("ftl", 1, y, PW - 2, C_LINE);
   string stp = (g_step == 3) ? "15 min" : (g_step == 6 ? "30 min" : (g_step == 12 ? "1 h" : "2 h"));
   string foot = "pas " + stp + (g_stepSel == 0 ? " (auto)" : "") + " " + G_DOT + " changements filtrés " + IntegerToString(InpMinStintMin) +
                 " min " + G_DOT + " fiches calculées depuis " + BeninHM(g_refTime) + " " + G_DOT + " journal détaillé : ForexAverage Rotation (MQL5/Files)";
   Text("foot", XL, y + 4, Fit(foot, FONT_TXT, 6, XR - XL), C_T3, FONT_TXT, 6);
   y += 20;
   g_H = y + 1;
   SetH("bg", S(g_H));
   EndPass();
   if(g_dirty)
      ChartRedraw();
   g_dirty = false;
  }

//==================================================================
//  POSITION, ACTIONS, ÉVÉNEMENTS
//==================================================================
void SavePos()
  {
   GlobalVariableSet(g_gv + "_x", g_px);
   GlobalVariableSet(g_gv + "_y", g_py);
   GlobalVariableSet(g_gv + "_c", g_collapsed ? 1 : 0);
   int f = 0;
   for(int i = 0; i < 3; i++)
      if(g_fold[i])
         f |= (1 << i);
   GlobalVariableSet(g_gv + "_f", f);
   GlobalVariableSet(g_gv + "_st", g_stepSel);
   GlobalVariableSet(g_gv + "_or", g_ordMode);
  }

void LoadPos()
  {
   if(GlobalVariableCheck(g_gv + "_c"))
      g_collapsed = (GlobalVariableGet(g_gv + "_c") > 0.5);
   if(GlobalVariableCheck(g_gv + "_f"))
     {
      int f = (int)GlobalVariableGet(g_gv + "_f");
      for(int i = 0; i < 3; i++)
         g_fold[i] = ((f & (1 << i)) != 0);
     }
   if(GlobalVariableCheck(g_gv + "_st"))
     {
      int st = (int)GlobalVariableGet(g_gv + "_st");
      g_stepSel = (st == 3 || st == 6 || st == 12) ? st : 0;
     }
   if(GlobalVariableCheck(g_gv + "_or"))
      g_ordMode = (GlobalVariableGet(g_gv + "_or") > 0.5) ? 1 : 0;
   if(GlobalVariableCheck(g_gv + "_x") && GlobalVariableCheck(g_gv + "_y"))
     {
      g_px = (int)GlobalVariableGet(g_gv + "_x");
      g_py = (int)GlobalVariableGet(g_gv + "_y");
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

void OnZone(const int z)
  {
   if(z >= Z_FOLD && z < Z_FOLD + 3)
     {
      g_fold[z - Z_FOLD] = !g_fold[z - Z_FOLD];
      SavePos();
     }
   DrawPanel();
  }

void RunAll()
  {
   Compute();
   UpdateHistory();
   ComputeHist();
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
      g_p[i].refOk = false;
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
   g_histReady = false;
   RunAll();
   DrawPanel();
  }

int OnInit()
  {
   G_UP  = ShortToString(0x25B2);   // ▲
   G_DN  = ShortToString(0x25BC);   // ▼
   G_ST  = ShortToString(0x25BA);   // ►
   G_LT  = ShortToString(0x25C4);   // ◄
   G_SQ  = ShortToString(0x25A0);   // ■
   G_DOT = ShortToString(0x00B7);   // ·
   G_GRIP = ShortToString(0x2261);  // ≡

   long dpi = TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   g_k = (dpi > 0 ? dpi / 96.0 : 1.0) * MathMax(70, MathMin(150, InpPanelScale)) / 100.0;

   BuildPairs();
   ParseSessions();
   for(int p = 0; p < 28; p++)
      for(int k = 0; k < 4; k++)
        {
         g_doT[p][k] = 0;
         g_doV[p][k] = 0;
        }
   IndicatorSetString(INDICATOR_SHORTNAME, "ForexAverage Historique");
   g_gv = "FAH_" + IntegerToString((int)ChartID() % 100000);
   SetFront();
   g_prevScroll = true;
   ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
   g_prevMouseEvt = (bool)ChartGetInteger(0, CHART_EVENT_MOUSE_MOVE);
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
   ObjectsDeleteAll(0, PFX, -1, -1);   // efface les objets laissés par une ancienne version
   LoadPos();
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
   ChartRedraw();
  }

int OnCalculate(const int rates_total,
                const int prev_calculated,
                const datetime &time[],
                const double &open[],
                const double &high[],
                const double &low[],
                const double &close[],
                const long &tick_volume[],
                const long &volume[],
                const int &spread[])
  {
   return rates_total;
  }

//==================================================================
//  v1.04 · ONGLET HISTORIQUE DU PANNEAU DEVISES
//  Devises publie l'onglet choisi et sa position ; l'Historique s'affiche juste sous son en-tête,
//  ou se cache entièrement (et ne dessine plus rien) quand l'onglet DUEL est choisi.
//==================================================================
string DhGV(const string k) { return "FA_dh_" + k + "_" + IntegerToString((long)ChartID()); }

// v1.05 : Devises est-il posé sur ce graphique ? (tant qu'il y est, l'Historique reste dans son onglet,
// même si Devises met plus de 15 s à recalculer — sinon le panneau se détachait puis revenait)
bool DevisesHere()
  {
   int n = ChartIndicatorsTotal(0, 0);
   for(int i = 0; i < n; i++)
      if(StringFind(ChartIndicatorName(0, 0, i), "ForexAverage Devises") == 0)
         return true;
   return false;
  }

bool Docked()
  {
   if(!InpDockDevises || !GlobalVariableCheck(DhGV("t")))
      return false;
   if(DevisesHere())
      return true;
   return (TimeLocal() - (datetime)(long)GlobalVariableGet(DhGV("t")) <= 15);
  }

// renvoie true si le panneau doit rester caché (rien à dessiner)
bool DockSync()
  {
   if(!Docked())
     {
      if(g_dockHidden)
        {
         g_dockHidden = false;
         ComputeHist();
         DrawPanel();
        }
      return false;
     }
   if(GlobalVariableGet(DhGV("tab")) < 0.5)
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
   int nx = (int)GlobalVariableGet(DhGV("x")), ny = (int)GlobalVariableGet(DhGV("y"));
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
     {
      ComputeHist();
      DrawPanel();
     }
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
   g_tick++;
   // prix et duels toutes les 2 s ; journal, fiche et panneau toutes les 6 s seulement
   Compute();
   UpdateHistory();
   if(DockSync())                          // v1.04 : onglet DUEL choisi dans Devises → rien à dessiner
      return;
   bool draw = (g_tick % 3 == 0 || !g_histReady);
   if(!draw || g_drag || NowMs() - g_lastMouseMs <= 300)
      return;
   ComputeHist();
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
   if(id == CHARTEVENT_CUSTOM + 7701)       // v1.04 : Devises a changé d'onglet ou bouge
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
      if(o == "bmaj")       { HardRefresh(); return; }
      else if(o == "bcol")  { g_collapsed = !g_collapsed; SavePos(); }
      else if(o == "brst")  { DefaultPos(); SavePos(); MoveAll(); }
      else if(o == "tp0")   { g_stepSel = 0;  g_viewOff = 0; SavePos(); }
      else if(o == "tp3")   { g_stepSel = 3;  g_viewOff = 0; SavePos(); }
      else if(o == "tp6")   { g_stepSel = 6;  g_viewOff = 0; SavePos(); }
      else if(o == "tp12")  { g_stepSel = 12; g_viewOff = 0; SavePos(); }
      else if(o == "to0")   { g_ordMode = 0; SavePos(); }
      else if(o == "to1")   { g_ordMode = 1; SavePos(); }
      else if(o == "tvl")   { g_viewOff -= VIS / 2; }
      else if(o == "tvr")   { g_viewOff += VIS / 2; }
      else if(o == "tvn")   { g_viewOff = 0; }
      else
         return;
      ComputeHist();
      DrawPanel();
     }
  }
//+------------------------------------------------------------------+
