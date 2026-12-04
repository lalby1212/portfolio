//+------------------------------------------------------------------+
//| ForexAverage_Devises.mq5                                          |
//| Les 8 devises comme sur Mataf, calculées dans MT5 avec les 28     |
//| paires : indice de chaque devise (moyenne contre les 7 autres),   |
//| force (MM50) et momentum (MACD) sur M5 · M15 · H1 · H4, fin de    |
//| correction H1, risque de retournement, incohérences entre UT.     |
//| Observation seulement : aucun ordre.                              |
//+------------------------------------------------------------------+
#property copyright "Forex Average LLC"
#property version   "1.12"
#property description "Les 8 devises à la Mataf dans MT5 : force et momentum sur 4 UT, fin de correction H1,"
#property description "risque de retournement (signaux testés sur 12 mois). Observation seulement : aucun ordre."
#property indicator_separate_window
#property indicator_buffers 8
#property indicator_plots   8
#property indicator_level1  0
#property indicator_levelcolor clrDimGray
#property indicator_levelstyle STYLE_DOT

#property indicator_label1 "USD"
#property indicator_type1  DRAW_LINE
#property indicator_color1 C'0x4C,0xAF,0x50'
#property indicator_width1 2
#property indicator_label2 "EUR"
#property indicator_type2  DRAW_LINE
#property indicator_color2 C'0x42,0x8B,0xE8'
#property indicator_width2 2
#property indicator_label3 "GBP"
#property indicator_type3  DRAW_LINE
#property indicator_color3 C'0xA8,0x6B,0xE0'
#property indicator_width3 2
#property indicator_label4 "JPY"
#property indicator_type4  DRAW_LINE
#property indicator_color4 C'0xE8,0xC5,0x3A'
#property indicator_width4 2
#property indicator_label5 "AUD"
#property indicator_type5  DRAW_LINE
#property indicator_color5 C'0xF0,0x8A,0x30'
#property indicator_width5 2
#property indicator_label6 "NZD"
#property indicator_type6  DRAW_LINE
#property indicator_color6 C'0x2F,0xC4,0xB2'
#property indicator_width6 2
#property indicator_label7 "CAD"
#property indicator_type7  DRAW_LINE
#property indicator_color7 C'0xE0,0x4A,0x4A'
#property indicator_width7 2
#property indicator_label8 "CHF"
#property indicator_type8  DRAW_LINE
#property indicator_color8 C'0xE8,0x7A,0xC0'
#property indicator_width8 2

#include <ForexAverage_Levels.mqh>   // v1.03 : fichier commun de niveaux (MQL5\Include)

//==================================================================
//  PARAMÈTRES
//==================================================================
input group "=== Symboles ==="
input string InpPrefix      = "";     // Préfixe des symboles chez ton courtier
input string InpSuffix      = "";     // Suffixe des symboles (ex. ".a", "m")

input group "=== Lignes (sous-fenêtre) ==="
input bool   InpCurves      = false;  // v1.03 : tracer les 8 courbes en bas (false = fenêtre réduite, plus de place)
input int    InpLineBars    = 400;    // Nombre de bougies tracées
input int    InpDayStartHour = 23;    // Heure (Bénin) d'ouverture de la journée pour les lignes et le duel
input int    InpBeninOffset  = 1;     // Heure du Bénin = heure GMT + (1)
input int    InpLondonH      = 9;     // v1.12 · Session : ouverture de Londres (heure Bénin)
input int    InpLondonM      = 0;     //    … minutes
input int    InpNYH          = 14;    // v1.12 · Session : ouverture de New York (heure Bénin)
input int    InpNYM          = 30;    //    … minutes

input group "=== Panneau ==="
input bool   InpShowPanel   = true;   // Afficher le tableau des devises
input int    InpPanelX      = 20;     // Position X de départ du tableau (ensuite : glisser l'en-tête)
input int    InpPanelY      = 40;     // Position Y de départ du tableau
input int    InpPanelScale  = 100;    // Taille en % (50 à 200)

input group "=== Signaux (valeurs du test sur 12 mois) ==="
input double InpForceBand   = 0.2;    // Force : écart à la MM50 au-delà de (ATR de l'indice)
input double InpDeepAtr     = 1.5;    // Retournement : repli profond au-delà de (ATR M15)
input int    InpZonesAgainst = 3;     // Retournement : nombre de zones contre la devise
input int    InpWindowBars  = 24;     // Réactions des paires sur leurs zones : fenêtre (bougies M5, 24 = 2 h)

//==================================================================
//  DONNÉES
//==================================================================
string CCY[8] = {"USD","EUR","GBP","JPY","AUD","NZD","CAD","CHF"};
string PN[28] = {"EURUSD","GBPUSD","AUDUSD","NZDUSD","USDCAD","USDCHF","USDJPY",
                 "EURGBP","EURAUD","EURNZD","EURCAD","EURCHF","EURJPY","GBPAUD","GBPNZD","GBPCAD",
                 "GBPCHF","GBPJPY","AUDNZD","AUDCAD","AUDCHF","AUDJPY","NZDCAD","NZDCHF","NZDJPY",
                 "CADCHF","CADJPY","CHFJPY"};
string   g_sym[28];
bool     g_ok[28];
int      g_b[28], g_q[28];

double   B0[], B1[], B2[], B3[], B4[], B5[], B6[], B7[];

// état par devise
int      g_wins[8];
double   g_avg[8];
int      g_rank[8];
int      g_camp[8];                  // +1 forte (≥ 6/7), -1 faible (≤ 1/7), 0 hors camp
int      g_force[8][4], g_mom[8][4]; // +1 pour, -1 contre, 0 neutre (dans le sens du camp, ou haussier si hors camp)
bool     g_fin[8], g_top[8];
double   g_pull[8];
int      g_zUp[8], g_zDn[8];
int      g_risk[8], g_signs[8];
string   g_inc[8];
// v1.03 · marché ouvert / fermé, duel de la semaine et du mois, netteté (ER), extrêmes des indices
bool     g_open = true;              // false = aucune cotation depuis 15 min : on lit la dernière séance
datetime g_lastQ = 0;                // heure de la dernière cotation (serveur)
datetime g_d0 = 0;                   // début de la journée de référence
int      g_wkW[8], g_mnW[8];         // duels gagnés depuis la clôture de la semaine / du mois précédent (-1 = inconnu)
double   g_wkA[8], g_mnA[8];
bool     g_wkYoung = false, g_mnYoung = false;
datetime g_wkT = 0, g_mnT = 0;
double   g_er1[8], g_er3[8];         // netteté du mouvement de l'indice sur 1 h et 3 h (0 à 1, -1 = inconnu)
int      g_hiAge[8][3], g_loAge[8][3];     // [0 jour · 1 semaine · 2 mois] minutes depuis le plus haut / plus bas de l'indice
double   g_hiDist[8][3], g_loDist[8][3];   // distance au plus haut / plus bas, en ATR M15 de l'indice
datetime g_heavyKey = 0;
double   g_k = 1.0;
int      g_scaleAdj = 0;
bool     g_collapsed = false;
// v1.09 · onglets DUEL / HISTORIQUE : l'Historique des rangs s'affiche à la place du tableau, au même endroit
int      g_tab = 0;

int      g_px = 20, g_py = 40;       // v1.01 : position du tableau (déplaçable à la souris, mémorisée)
bool     g_drag = false;
int      g_dx = 0, g_dy = 0;
#define  PANEL_W 840
string   PosGV(const string k) { return "FAD_" + k + "_" + IntegerToString((long)ChartID()); }
const string PFX = "FAD_";
ENUM_TIMEFRAMES TFS[4] = {PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4};
string   TFN[4] = {"M5","M15","H1","H4"};

#define C_BG    C'0x14,0x17,0x1E'
#define C_HEAD  C'0x1C,0x21,0x2B'
#define C_LINE  C'0x2C,0x33,0x40'
#define C_T1    C'0xE6,0xE9,0xEF'
#define C_T2    C'0xA9,0xB1,0xBF'
#define C_T3    C'0x6F,0x78,0x88'
#define C_BULL  C'0x3F,0xC3,0x7A'
#define C_BEAR  C'0xE5,0x5B,0x5B'
#define C_WARN  C'0xE8,0xB3,0x3A'
#define FONT    "Segoe UI"
#define FONTB   "Segoe UI Semibold"

//==================================================================
//  OUTILS
//==================================================================
string Resolve(const string name)
  {
   string s = InpPrefix + name + InpSuffix;
   if(SymbolSelect(s, true))
      return s;
   int tot = SymbolsTotal(false);
   for(int i = 0; i < tot; i++)
     {
      string x = SymbolName(i, false);
      if(StringFind(x, name) >= 0 && SymbolSelect(x, true))
         return x;
     }
   return "";
  }

int CcyIndex(const string c)
  {
   for(int i = 0; i < 8; i++)
      if(CCY[i] == c)
         return i;
   return -1;
  }

double Ema(const double prev, const double x, const int n) { return prev + (x - prev) * 2.0 / (n + 1.0); }
int    S(const double v) { return (int)MathRound(v * g_k); }
int    FS(const double pt) { return (int)MathMax(5, MathRound(pt * g_k)); }

// début de la journée (23 h au Bénin) en heure du serveur, pour l'instant t
datetime DayStart(const datetime t)
  {
   long off = (long)(TimeTradeServer() - TimeGMT());              // décalage serveur - GMT
   long benin = (long)t - off + InpBeninOffset * 3600;             // t en heure du Bénin
   long d0 = benin - (benin % 86400) + (long)InpDayStartHour * 3600;
   if(d0 > benin)
      d0 -= 86400;
   return (datetime)(d0 - InpBeninOffset * 3600 + off);
  }

// clôture de la paire à l'instant t (dernière bougie M5 dont l'heure est <= t)
double CloseAt(const int p, const datetime t)
  {
   int sh = iBarShift(g_sym[p], PERIOD_M5, t, false);
   if(sh < 0)
      return 0;
   return iClose(g_sym[p], PERIOD_M5, sh);
  }

//==================================================================
//  DUEL (direct)
//==================================================================
// v1.03 : compte les duels d'après une variation par paire (même règle que le duel du jour)
void DuelFrom(const double &pc[], const bool &has[], int &w[], double &a[], int &used)
  {
   used = 0;
   for(int c = 0; c < 8; c++)
     {
      w[c] = 0;
      a[c] = 0;
     }
   for(int p = 0; p < 28; p++)
     {
      if(!has[p])
         continue;
      used++;
      if(pc[p] > 0)
         w[g_b[p]]++;
      else if(pc[p] < 0)
         w[g_q[p]]++;
      a[g_b[p]] += pc[p] / 7.0;
      a[g_q[p]] -= pc[p] / 7.0;
     }
  }

void ComputeDuel()
  {
   // v1.03 : le week-end (aucune cotation depuis 15 min), on lit la dernière séance au lieu d'un duel vide à 0/7
   datetime now = TimeTradeServer(), lastq = 0;
   for(int p = 0; p < 28; p++)
     {
      if(!g_ok[p])
         continue;
      datetime tq = (datetime)SymbolInfoInteger(g_sym[p], SYMBOL_TIME);
      if(tq > lastq)
         lastq = tq;
     }
   g_lastQ = lastq;
   g_open = (lastq > 0 && (long)(now - lastq) <= 900);
   datetime d0 = DayStart((g_open || lastq <= 0) ? now : lastq);
   g_d0 = d0;
   double pc[28];
   for(int p = 0; p < 28; p++)
     {
      pc[p] = 0;
      if(!g_ok[p])
         continue;
      MqlTick t;
      double ref = CloseAt(p, d0 - 1);
      if(ref <= 0 || !SymbolInfoTick(g_sym[p], t) || t.bid <= 0)
         continue;
      pc[p] = (t.bid / ref - 1.0) * 100.0;
     }
   for(int c = 0; c < 8; c++)
     {
      g_wins[c] = 0;
      g_avg[c] = 0;
     }
   for(int p = 0; p < 28; p++)
     {
      if(!g_ok[p])
         continue;
      if(pc[p] > 0)
         g_wins[g_b[p]]++;
      else if(pc[p] < 0)
         g_wins[g_q[p]]++;
      g_avg[g_b[p]] += pc[p] / 7.0;
      g_avg[g_q[p]] -= pc[p] / 7.0;
     }
   int ord[8];
   for(int c = 0; c < 8; c++)
      ord[c] = c;
   for(int x = 0; x < 8; x++)
      for(int y = x + 1; y < 8; y++)
         if(g_wins[ord[y]] > g_wins[ord[x]] || (g_wins[ord[y]] == g_wins[ord[x]] && g_avg[ord[y]] > g_avg[ord[x]]))
           {
            int t = ord[x];
            ord[x] = ord[y];
            ord[y] = t;
           }
   for(int k = 0; k < 8; k++)
      g_rank[k] = ord[k];
   for(int c = 0; c < 8; c++)
      g_camp[c] = (g_wins[c] >= 6) ? 1 : (g_wins[c] <= 1 ? -1 : 0);
   // v1.03 · duel de la semaine et du mois : prix actuel contre la clôture de la semaine / du mois précédent
   //         (niveaux du fichier commun, donc les mêmes que Pivots, Analyste et Gate)
   double pw[28], pm[28];
   bool hw[28], hm[28];
   for(int p = 0; p < 28; p++)
     {
      pw[p] = 0;
      pm[p] = 0;
      hw[p] = false;
      hm[p] = false;
      if(!g_ok[p])
         continue;
      MqlTick t;
      if(!SymbolInfoTick(g_sym[p], t) || t.bid <= 0)
         continue;
      FALSet fs;
      FAL_Get(g_sym[p], fs);
      if(fs.weekOk && FAL_Valid(fs.PWC))
        {
         pw[p] = (t.bid / fs.PWC - 1.0) * 100.0;
         hw[p] = true;
        }
      if(fs.monthOk && FAL_Valid(fs.PMC))
        {
         pm[p] = (t.bid / fs.PMC - 1.0) * 100.0;
         hm[p] = true;
        }
     }
   int uw = 0, um = 0;
   DuelFrom(pw, hw, g_wkW, g_wkA, uw);
   DuelFrom(pm, hm, g_mnW, g_mnA, um);
   if(uw < 24)                         // trop de paires sans historique : on n'affiche rien plutôt qu'un faux duel
      for(int c = 0; c < 8; c++)
         g_wkW[c] = -1;
   if(um < 24)
      for(int c = 0; c < 8; c++)
         g_mnW[c] = -1;
   FALSet f0;
   FAL_Get(g_sym[0], f0);
   g_wkT = f0.wkT;
   g_mnT = f0.mnT;
   g_wkYoung = g_open && FAL_WeekYoung(f0);
   g_mnYoung = FAL_MonthYoung(g_sym[0], f0);
  }

//==================================================================
//  INDICES PAR UT (bougies clôturées, alignées par position)
//==================================================================
bool CcySeries(const int c, const ENUM_TIMEFRAMES tf, const int n, double &y[])
  {
   ArrayResize(y, n);
   ArrayInitialize(y, 0);
   int used = 0;
   for(int p = 0; p < 28; p++)
     {
      if(!g_ok[p] || (g_b[p] != c && g_q[p] != c))
         continue;
      double cl[];
      if(CopyClose(g_sym[p], tf, 1, n, cl) != n)
         continue;
      double sg = (g_b[p] == c) ? 1.0 : -1.0;
      for(int i = 0; i < n; i++)
         y[i] += sg * MathLog(cl[i]) * 1e4;
      used++;
     }
   if(used < 5)
      return false;
   for(int i = 0; i < n; i++)
      y[i] /= used;
   return true;
  }

// force (MM50 ± bande ATR), momentum (MACD ligne + histogramme), orientés par `dir`
void ForceMom(const double &y[], const int dir, int &f, int &m, double &atr)
  {
   int n = ArraySize(y);
   double e50 = y[0], e12 = y[0], e26 = y[0], sig = 0, mac = 0, a = 0;
   for(int i = 1; i < n; i++)
     {
      e50 = Ema(e50, y[i], 50);
      e12 = Ema(e12, y[i], 12);
      e26 = Ema(e26, y[i], 26);
      mac = e12 - e26;
      sig = (i == 1) ? mac : Ema(sig, mac, 9);
      double tr = MathAbs(y[i] - y[i - 1]);
      a = (i == 1) ? tr : a + (tr - a) / 14.0;
     }
   atr = a * 1.25;
   double d = dir * (y[n - 1] - e50), h = dir * (mac - sig), l = dir * mac;
   f = (d > InpForceBand * atr) ? 1 : (d < -InpForceBand * atr ? -1 : 0);
   m = (l > 0 && h > 0) ? 1 : ((l < 0 && h < 0) ? -1 : 0);
  }

// dernier couple de creux (lows) ou de sommets confirmé il y a moins de 6 bougies
bool LastDiv(const double &y[], const bool lows)
  {
   int n = ArraySize(y), K = 3, a = -1, b = -1;
   double o[];
   ArrayResize(o, n);
   double e12 = y[0], e26 = y[0];
   for(int i = 0; i < n; i++)
     {
      e12 = Ema(e12, y[i], 12);
      e26 = Ema(e26, y[i], 26);
      o[i] = e12 - e26;
     }
   for(int i = K; i < n - K; i++)
     {
      bool piv = true;
      for(int j = i - K; j <= i + K && piv; j++)
         if(j != i && (lows ? y[j] < y[i] : y[j] > y[i]))
            piv = false;
      if(piv)
        {
         a = b;
         b = i;
        }
     }
   if(a < 0 || b - a > 40 || (n - 1) - (b + K) >= 6)
      return false;
   if(lows)
      return (y[b] < y[a] && o[b] > o[a]);
   return (y[b] > y[a] && o[b] < o[a]);
  }

//==================================================================
//  RÉACTIONS DES PAIRES SUR LEURS ZONES (même règle que l'Analyste)
//==================================================================
int PairLevels(const int p, double &L[])
  {
   MqlRates d[];
   int nd = CopyRates(g_sym[p], PERIOD_D1, 0, 8, d);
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
   double H = d[y].high, B = d[y].low, Cl = d[y].close, P = (H + B + Cl) / 3.0;
   ArrayResize(L, 9);
   L[0] = P;
   L[1] = 2 * P - B;
   L[2] = 2 * P - H;
   L[3] = P + (H - B);
   L[4] = P - (H - B);
   L[5] = H;
   L[6] = B;
   L[7] = d[nd - 1].open;
   MqlRates w[];
   if(CopyRates(g_sym[p], PERIOD_W1, 0, 1, w) == 1)
     {
      L[8] = w[0].open;
      return 9;
     }
   return 8;
  }

// +1 la paire est repartie vers le haut d'une zone, -1 vers le bas, 0 rien de récent
int PairReaction(const int p)
  {
   double L[];
   int nl = PairLevels(p, L);
   if(nl == 0)
      return 0;
   MqlRates r[];
   int n = CopyRates(g_sym[p], PERIOD_M5, 0, 300, r);
   MqlRates m[];
   int nm = CopyRates(g_sym[p], PERIOD_M15, 1, 30, m);
   if(n < 60 || nm < 16)
      return 0;
   double a = 0;
   for(int i = 1; i < nm; i++)
     {
      double tr = MathMax(m[i].high - m[i].low, MathMax(MathAbs(m[i].high - m[i - 1].close), MathAbs(m[i].low - m[i - 1].close)));
      a = (i == 1) ? tr : (a * 13.0 + tr) / 14.0;
     }
   if(a <= 0)
      return 0;
   datetime d0 = iTime(g_sym[p], PERIOD_D1, 0);
   int s0 = n - 1;
   while(s0 > 0 && r[s0 - 1].time >= d0)
      s0--;
   int last = n - 2, dep = 0, depAt = -1;
   int touch[];
   ArrayResize(touch, nl);
   ArrayInitialize(touch, -999);
   for(int k = s0 + 1; k <= last; k++)
     {
      for(int q = 0; q < nl; q++)
        {
         if(MathAbs(r[k].close - L[q]) > 0.3 * a || k - touch[q] < 12)
            continue;
         int from = 0;
         for(int j = MathMax(s0, k - 12); j < k; j++)
           {
            double dv = r[j].close - L[q];
            if(dv >= a)
               from = 1;
            if(dv <= -a)
               from = -1;
           }
         if(from == 0)
            continue;
         touch[q] = k;
         for(int j = k + 1; j <= last; j++)
           {
            double v = (r[j].close - L[q]) / a * from;
            if(v >= 1.0)
              {
               dep = from;
               depAt = j;
               break;
              }
            if(v <= -0.6)
              {
               dep = -from;
               depAt = j;
               break;
              }
           }
        }
     }
   if(depAt < 0 || last - depAt > InpWindowBars)
      return 0;
   return dep;
  }

//==================================================================
//  v1.03 · NETTETÉ (ER) ET EXTRÊMES DES INDICES
//==================================================================
// ER = chemin net / chemin parcouru sur les k dernières bougies (1 = mouvement propre, 0 = va-et-vient)
double ErOf(const double &y[], const int k)
  {
   int n = ArraySize(y);
   if(n < k + 1)
      return -1;
   double net = MathAbs(y[n - 1] - y[n - 1 - k]), path = 0;
   for(int i = n - k; i < n; i++)
      path += MathAbs(y[i] - y[i - 1]);
   return (path > 0) ? net / path : 0;
  }

// plus haut / plus bas d'un indice sur la période, âge (minutes) et distance (ATR M15 de l'indice)
void ExtOf(const double &y[], const int barMin, const double atr, int &hiAge, int &loAge, double &hiDist, double &loDist)
  {
   hiAge = -1;
   loAge = -1;
   hiDist = -1;
   loDist = -1;
   int n = ArraySize(y);
   if(n < 3 || atr <= 0)
      return;
   int ih = 0, il = 0;
   for(int i = 1; i < n; i++)
     {
      if(y[i] >= y[ih])
         ih = i;
      if(y[i] <= y[il])
         il = i;
     }
   hiAge = (n - 1 - ih) * barMin;
   loAge = (n - 1 - il) * barMin;
   hiDist = (y[ih] - y[n - 1]) / atr;
   loDist = (y[n - 1] - y[il]) / atr;
  }

//==================================================================
//  v1.06 · QUALITÉ DU DUEL ET RÉGIME (test 12 mois, ~19 000 moments avec un 1×1 tenu)
//  Qualité /5 : duel plein (7/7 et 0/7) · âge > 30 min · 0 rotation du n°1 / n°8 sur 1 h
//               · écart forte - faible > 0,527 % · avance sur les n°2 > 0,302 %
//    le duel tient 2 h : 0/5 → 50 % · 1 → 67 % · 2 → 79 % · 3 → 82 % · 4 → 93 % · 5 → 95 %
//  Dispersion relative (écart-type des 8 devises ÷ la normale de l'heure) :
//    < 0,7 → 62 % · 0,7-1 → 77 % · 1-1,4 → 84 % · > 1,4 → 92 %
//  Le classement des bougies passées est recalculé à partir des clôtures M5 : un redémarrage ne perd rien.
//==================================================================
#define HIST_N 145
int      g_hS1[HIST_N], g_hW1[HIST_N];
datetime g_hD0[HIST_N];
datetime g_hT[HIST_N];                 // v1.08 : heure de chaque bougie de l'historique (calcul incrémental)
double   g_hDisp[HIST_N];
int      g_hN = 0;
int      g_dqAge = -1, g_dqRot = -1, g_dqScore = -1, g_dqBits = 0, g_dispTrend = 0;
double   g_dqGap = 0, g_dqLead = 0, g_dispRel = -1;
// normale de la dispersion par heure du Bénin (médiane sur 12 mois, 0 h à 23 h)
double   DISP_MED[24] = {0.0569, 0.0694, 0.0851, 0.1025, 0.1221, 0.1293, 0.1331, 0.1396, 0.1473, 0.1564, 0.1680, 0.1796,
                         0.1862, 0.1925, 0.2061, 0.2202, 0.2339, 0.2431, 0.2488, 0.2505, 0.2525, 0.2550, 0.2558, 0.0338};

double StdOf(const double &a[])
  {
   double m = 0, v = 0;
   for(int c = 0; c < 8; c++)
      m += a[c] / 8.0;
   for(int c = 0; c < 8; c++)
      v += (a[c] - m) * (a[c] - m) / 8.0;
   return MathSqrt(v);
  }

int BeninHour(const datetime serverT)
  {
   long off = (long)(TimeTradeServer() - TimeGMT());
   MqlDateTime t;
   TimeToStruct((datetime)((long)serverT - off + InpBeninOffset * 3600), t);
   return t.hour;
  }

// n°1 et n°8 à la clôture de la bougie M5 qui commence à t (même règle que le duel en direct)
void RankAt(const datetime t, int &s1, int &w1, datetime &d0, double &disp)
  {
   d0 = DayStart(t);
   double pc[28];
   bool has[28];
   for(int p = 0; p < 28; p++)
     {
      pc[p] = 0;
      has[p] = g_ok[p];
      if(!g_ok[p])
         continue;
      double now = CloseAt(p, t), ref = CloseAt(p, d0 - 1);
      if(now > 0 && ref > 0)
         pc[p] = (now / ref - 1.0) * 100.0;
     }
   int w[8], used = 0;
   double a[8];
   DuelFrom(pc, has, w, a, used);
   s1 = 0;
   w1 = 0;
   for(int c = 1; c < 8; c++)
     {
      if(w[c] > w[s1] || (w[c] == w[s1] && a[c] > a[s1]))
         s1 = c;
      if(w[c] < w[w1] || (w[c] == w[w1] && a[c] < a[w1]))
         w1 = c;
     }
   disp = StdOf(a);
  }

// v1.10 (règle de Bil) : classement final de la VEILLE (1 = la plus forte, 8 = la plus faible).
// Une devise 1re ou 8e hier qui change de camp aujourd'hui est en correction : on la marque entre parenthèses.
int      g_yRank[8] = {0, 0, 0, 0, 0, 0, 0, 0};
datetime g_yDay = 0;
void YesterdayRank()
  {
   datetime d0 = DayStart(TimeCurrent());
   if(d0 == g_yDay)
      return;
   int ref = -1;
   for(int p = 0; p < 28 && ref < 0; p++)
      if(g_ok[p])
         ref = p;
   if(ref < 0)
      return;
   datetime e = d0 - 1, s0 = DayStart(e);
   for(int k = 0; k < 4; k++)                           // jour sans cotation (week-end) : on remonte
     {
      if(iBarShift(g_sym[ref], PERIOD_M5, s0 - 1, false) != iBarShift(g_sym[ref], PERIOD_M5, e, false))
         break;
      e = s0 - 1;
      s0 = DayStart(e);
     }
   double pc[28];
   bool has[28];
   int got = 0;
   for(int p = 0; p < 28; p++)
     {
      pc[p] = 0;
      has[p] = false;
      if(!g_ok[p])
         continue;
      double now = CloseAt(p, e), ref0 = CloseAt(p, s0 - 1);
      if(now > 0 && ref0 > 0)
        {
         pc[p] = (now / ref0 - 1.0) * 100.0;
         has[p] = true;
         got++;
        }
     }
   if(got < 20)
      return;                                           // historique pas encore chargé : on réessaiera
   int w[8], used = 0;
   double a[8];
   DuelFrom(pc, has, w, a, used);
   for(int c = 0; c < 8; c++)
     {
      int pos = 1;
      for(int o = 0; o < 8; o++)
         if(o != c && (w[o] > w[c] || (w[o] == w[c] && a[o] > a[c])))
            pos++;
      g_yRank[c] = pos;
     }
   g_yDay = d0;
  }
// la devise c est-elle « en correction de la veille » ? (8e hier et dans les 2 premières aujourd'hui, ou l'inverse)
bool YFlip(const int c)
  {
   int today = 1;
   for(int k = 0; k < 8; k++)
      if(g_rank[k] == c)
         today = k + 1;
   return (g_yRank[c] == 8 && today <= 2) || (g_yRank[c] == 1 && today >= 7);
  }

// une fois par bougie M5 : classement des 145 dernières bougies closes (12 h)
void BuildHistory()
  {
   // v1.08 : à chaque nouvelle bougie, on ne calcule que la dernière (au lieu des 145)
   datetime t1 = iTime(g_sym[0], PERIOD_M5, 1);
   if(t1 <= 0)
      return;
   if(g_hN > 0 && g_hT[0] == t1)
      return;
   if(g_hN >= 2 && iTime(g_sym[0], PERIOD_M5, 2) == g_hT[0])
     {
      int m = MathMin(g_hN, HIST_N - 1);
      for(int i = m; i > 0; i--)
        {
         g_hS1[i] = g_hS1[i - 1];
         g_hW1[i] = g_hW1[i - 1];
         g_hD0[i] = g_hD0[i - 1];
         g_hDisp[i] = g_hDisp[i - 1];
         g_hT[i] = g_hT[i - 1];
        }
      g_hN = m + 1;
      g_hT[0] = t1;
      RankAt(t1, g_hS1[0], g_hW1[0], g_hD0[0], g_hDisp[0]);
      return;
     }
   g_hN = 0;
   for(int sh = 1; sh <= HIST_N; sh++)
     {
      datetime t = iTime(g_sym[0], PERIOD_M5, sh);
      if(t <= 0)
         break;
      RankAt(t, g_hS1[g_hN], g_hW1[g_hN], g_hD0[g_hN], g_hDisp[g_hN]);
      g_hT[g_hN] = t;
      g_hN++;
     }
  }

// à chaque passage : âge, rotations, qualité /5, régime (avec le classement en direct)
void DuelQuality()
  {
   int s = g_rank[0], w = g_rank[7], s2 = g_rank[1], w2 = g_rank[6];
   int age = 0;
   for(int i = 0; i < g_hN; i++)
     {
      if(g_hS1[i] == s && g_hW1[i] == w && g_hD0[i] == g_d0)
         age++;
      else
         break;
     }
   g_dqAge = (g_hN > 0) ? age * 5 : -1;                      // minutes (bougies closes avec le même duel)
   g_dqRot = -1;
   if(g_hN >= 12)
     {
      int rot = 0, ps = s, pw = w;
      for(int i = 0; i < 12; i++)
        {
         if(g_hS1[i] != ps || g_hW1[i] != pw)
            rot++;
         ps = g_hS1[i];
         pw = g_hW1[i];
        }
      g_dqRot = rot;
     }
   g_dqGap = g_avg[s] - g_avg[w];
   g_dqLead = (g_avg[s] - g_avg[s2]) + (g_avg[w2] - g_avg[w]);
   bool held = (g_wins[s] >= 6 && g_wins[w] <= 1);
   g_dqBits = 0;
   g_dqScore = -1;
   if(held)
     {
      if(g_wins[s] == 7 && g_wins[w] == 0)
         g_dqBits |= 1;
      if(age > 6)
         g_dqBits |= 2;
      if(g_dqRot == 0)
         g_dqBits |= 4;
      if(g_dqGap > 0.527)
         g_dqBits |= 8;
      if(g_dqLead > 0.302)
         g_dqBits |= 16;
      g_dqScore = 0;
      for(int b = 0; b < 5; b++)
         if((g_dqBits & (1 << b)) != 0)
            g_dqScore++;
     }
   double disp = StdOf(g_avg);
   int h = BeninHour(g_open ? TimeTradeServer() : g_lastQ);
   g_dispRel = (DISP_MED[h] > 0) ? disp / DISP_MED[h] : -1;
   g_dispTrend = 0;
   if(g_hN >= 12)
     {
      double dd = disp - g_hDisp[11];
      g_dispTrend = (dd > 0.0263) ? 1 : (dd < -0.0072 ? -1 : 0);
     }
  }

//==================================================================
//  v1.07 · ENTRÉE AU PLUS PROCHE (test 12 mois sur les données FTMO de Bil, avec mèches)
//  Duel tenu + la paire revient sur le niveau le plus proche derrière le prix, après s'en être
//  éloignée d'au moins 1 ATR M15 : +0,40 à +0,57 ATR par entrée, contre -0,07 en entrant n'importe quand.
//  Le type de niveau ne change rien (vrais et faux niveaux : même résultat).
//  Gestion testée : stop 1 ATR derrière le niveau, sortie quand le duel casse → 43-45 % de gagnants.
//  Pour les 4 cases de la grille : 0 rien · 1 approche (≤ 0,8 ATR) · 2 SUR LE NIVEAU · 3 niveau cassé.
//==================================================================
string   ELV[17] = {"P", "R1", "S1", "R2", "S2", "R3", "S3", "Ouv", "H veille", "B veille", "Ouv sem",
                    "PWH", "PWL", "PMH", "PML", "Ouv mois", "Clôt mois"};
int      g_eP[4], g_eSide[4], g_eSt[4], g_eLvl[4], g_eDg[4];
double   g_ePx[4], g_eDist[4], g_eStop1[4], g_eStop15[4], g_eAtr[4];

double AtrM15(const int p)
  {
   MqlRates m[];
   int nm = CopyRates(g_sym[p], PERIOD_M15, 1, 30, m);
   if(nm < 16)
      return 0;
   double a = 0;
   for(int i = 1; i < nm; i++)
     {
      double tr = MathMax(m[i].high - m[i].low, MathMax(MathAbs(m[i].high - m[i - 1].close), MathAbs(m[i].low - m[i - 1].close)));
      a = (i == 1) ? tr : (a * 13.0 + tr) / 14.0;
     }
   return a;
  }

int PairOfCcy(const int a, const int b, int &side)
  {
   for(int p = 0; p < 28; p++)
     {
      if(g_b[p] == a && g_q[p] == b)
        {
         side = 1;
         return p;
        }
      if(g_b[p] == b && g_q[p] == a)
        {
         side = -1;
         return p;
        }
     }
   side = 0;
   return -1;
  }

void EntryWatch()
  {
   int sA[4], wA[4];
   sA[0] = g_rank[0]; wA[0] = g_rank[7];
   sA[1] = g_rank[0]; wA[1] = g_rank[6];
   sA[2] = g_rank[1]; wA[2] = g_rank[7];
   sA[3] = g_rank[1]; wA[3] = g_rank[6];
   for(int k = 0; k < 4; k++)
     {
      g_eP[k] = -1;
      g_eSide[k] = 0;
      g_eSt[k] = 0;
      g_eLvl[k] = -1;
      g_eDg[k] = 5;
      g_ePx[k] = 0;
      g_eDist[k] = -1;
      g_eStop1[k] = 0;
      g_eStop15[k] = 0;
      g_eAtr[k] = 0;
      if(!g_open)
         continue;
      int sd = 0, p = PairOfCcy(sA[k], wA[k], sd);
      if(p < 0 || !g_ok[p])
         continue;
      g_eP[k] = p;
      g_eSide[k] = sd;
      g_eDg[k] = (int)SymbolInfoInteger(g_sym[p], SYMBOL_DIGITS);
      if(!(g_wins[sA[k]] >= 6 && g_wins[wA[k]] <= 1))        // duel tenu sur cette case seulement
         continue;
      double a = AtrM15(p);
      MqlTick t;
      if(a <= 0 || !SymbolInfoTick(g_sym[p], t) || t.bid <= 0)
         continue;
      FALSet fs;
      FAL_Get(g_sym[p], fs);
      if(!fs.dayOk)
         continue;
      double L[17];
      L[0] = fs.P; L[1] = fs.R1; L[2] = fs.S1; L[3] = fs.R2; L[4] = fs.S2; L[5] = fs.R3; L[6] = fs.S3;
      L[7] = fs.Ouv; L[8] = fs.HV; L[9] = fs.BV; L[10] = fs.OuvSem;
      L[11] = fs.PWH; L[12] = fs.PWL; L[13] = fs.PMH; L[14] = fs.PML; L[15] = fs.OuvMois; L[16] = fs.PMC;
      double px = t.bid;
      int best = -1;
      for(int q = 0; q < 17; q++)
        {
         if(!FAL_Valid(L[q]))
            continue;
         double d = sd * (px - L[q]);
         if(d < -0.3 * a)
            continue;                                         // niveau devant le prix : pas un repli
         if(best < 0 || d < sd * (px - L[best]))
            best = q;
        }
      if(best < 0)
         continue;
      double lv = L[best];
      g_eLvl[k] = best;
      g_ePx[k] = lv;
      g_eAtr[k] = a;
      g_eDist[k] = sd * (px - lv) / a;
      g_eStop1[k] = lv - sd * 1.0 * a;
      g_eStop15[k] = lv - sd * 1.5 * a;
      // le prix s'est-il éloigné d'au moins 1 ATR de ce niveau depuis 1 h (même journée) ?
      MqlRates r[];
      int n = CopyRates(g_sym[p], PERIOD_M5, 1, 12, r);
      datetime d0 = iTime(g_sym[p], PERIOD_D1, 0);
      bool came = false;
      for(int i = 0; i < n; i++)
        {
         if(r[i].time < d0)
            continue;
         double ex = (sd > 0) ? (r[i].high - lv) / a : (lv - r[i].low) / a;
         if(ex >= 1.0)
            came = true;
        }
      double lo = iLow(g_sym[p], PERIOD_M5, 0), hi = iHigh(g_sym[p], PERIOD_M5, 0);
      bool touch = (sd > 0) ? (lo <= lv + 0.3 * a) : (hi >= lv - 0.3 * a);
      bool broke = (sd > 0) ? (lo <= lv - 0.6 * a) : (hi >= lv + 0.6 * a);
      if(broke)
         g_eSt[k] = 3;
      else if(came && touch)
         g_eSt[k] = 2;
      else if(came && g_eDist[k] <= 0.8)
         g_eSt[k] = 1;
     }
  }

//==================================================================
//  v1.05 · NIVEAUX TOUCHÉS PAR CHAQUE PAIRE (pour Résumé) — LECTURE SEULEMENT
//  Même règle que PairReaction (copie fidèle), mais elle dit EN PLUS quel niveau et
//  si c'est un rejet ou une cassure. PairReaction et les comptes validés ne changent pas :
//  ces infos ne servent qu'à l'affichage.
//==================================================================
int      g_rxDir[28][2], g_rxLvl[28][2], g_rxTyp[28][2], g_rxAge[28][2];   // [paire][0 jour · 1 majeur]
double   g_rxPx[28][2];

// dir : +1 la paire est repartie vers le haut, -1 vers le bas · typ : 1 rejet (le niveau a tenu), 2 cassure
void React(const int p, const double &L[], const int nl, int &dir, int &lvl, int &typ, int &age)
  {
   dir = 0;
   lvl = -1;
   typ = 0;
   age = -1;
   if(nl <= 0)
      return;
   MqlRates r[];
   int n = CopyRates(g_sym[p], PERIOD_M5, 0, 300, r);
   MqlRates m[];
   int nm = CopyRates(g_sym[p], PERIOD_M15, 1, 30, m);
   if(n < 60 || nm < 16)
      return;
   double a = 0;
   for(int i = 1; i < nm; i++)
     {
      double tr = MathMax(m[i].high - m[i].low, MathMax(MathAbs(m[i].high - m[i - 1].close), MathAbs(m[i].low - m[i - 1].close)));
      a = (i == 1) ? tr : (a * 13.0 + tr) / 14.0;
     }
   if(a <= 0)
      return;
   datetime d0 = iTime(g_sym[p], PERIOD_D1, 0);
   int s0 = n - 1;
   while(s0 > 0 && r[s0 - 1].time >= d0)
      s0--;
   int last = n - 2, dep = 0, depAt = -1, depLvl = -1, depFrom = 0;
   int touch[];
   ArrayResize(touch, nl);
   ArrayInitialize(touch, -999);
   for(int k = s0 + 1; k <= last; k++)
     {
      for(int q = 0; q < nl; q++)
        {
         if(L[q] <= 0 || MathAbs(r[k].close - L[q]) > 0.3 * a || k - touch[q] < 12)
            continue;
         int from = 0;
         for(int j = MathMax(s0, k - 12); j < k; j++)
           {
            double dv = r[j].close - L[q];
            if(dv >= a)
               from = 1;
            if(dv <= -a)
               from = -1;
           }
         if(from == 0)
            continue;
         touch[q] = k;
         for(int j = k + 1; j <= last; j++)
           {
            double v = (r[j].close - L[q]) / a * from;
            if(v >= 1.0)
              {
               dep = from;
               depAt = j;
               depLvl = q;
               depFrom = from;
               break;
              }
            if(v <= -0.6)
              {
               dep = -from;
               depAt = j;
               depLvl = q;
               depFrom = from;
               break;
              }
           }
        }
     }
   if(depAt < 0 || last - depAt > InpWindowBars)
      return;
   dir = dep;
   lvl = depLvl;
   typ = (dep == depFrom) ? 1 : 2;
   age = (last - depAt) * 5;
  }

void ReactAll()
  {
   for(int p = 0; p < 28; p++)
     {
      for(int e = 0; e < 2; e++)
        {
         g_rxDir[p][e] = 0;
         g_rxLvl[p][e] = -1;
         g_rxTyp[p][e] = 0;
         g_rxAge[p][e] = -1;
         g_rxPx[p][e] = 0;
        }
      if(!g_ok[p])
         continue;
      double L[];
      int nl = PairLevels(p, L);                       // niveaux du jour : les mêmes que pour les comptes validés
      React(p, L, nl, g_rxDir[p][0], g_rxLvl[p][0], g_rxTyp[p][0], g_rxAge[p][0]);
      if(g_rxLvl[p][0] >= 0 && g_rxLvl[p][0] < nl)
         g_rxPx[p][0] = L[g_rxLvl[p][0]];
      FALSet fs;                                       // niveaux majeurs (semaine, mois) : à part, jamais comptés
      FAL_Get(g_sym[p], fs);
      double M[6];
      M[0] = fs.PWH;
      M[1] = fs.PWL;
      M[2] = fs.PMH;
      M[3] = fs.PML;
      M[4] = fs.OuvMois;
      M[5] = fs.PMC;
      React(p, M, 6, g_rxDir[p][1], g_rxLvl[p][1], g_rxTyp[p][1], g_rxAge[p][1]);
      if(g_rxLvl[p][1] >= 0)
         g_rxPx[p][1] = M[g_rxLvl[p][1]];
     }
  }

//==================================================================
//  CALCULS LOURDS (une fois par bougie M5)
//==================================================================
void Heavy()
  {
   for(int c = 0; c < 8; c++)
     {
      g_zUp[c] = 0;
      g_zDn[c] = 0;
     }
   ReactAll();                                         // v1.05 : pour l'affichage seulement
   BuildHistory();                                     // v1.06 : classement des 12 dernières heures
   YesterdayRank();                                    // v1.10 : 1re et 8e de la veille
   for(int p = 0; p < 28; p++)
     {
      if(!g_ok[p])
         continue;
      int d = PairReaction(p);
      if(d > 0)
        {
         g_zUp[g_b[p]]++;
         g_zDn[g_q[p]]++;
        }
      else if(d < 0)
        {
         g_zDn[g_b[p]]++;
         g_zUp[g_q[p]]++;
        }
     }
   for(int c = 0; c < 8; c++)
     {
      int dir = (g_camp[c] != 0) ? g_camp[c] : ((g_avg[c] >= 0) ? 1 : -1);
      double atr15 = 0;
      for(int k = 0; k < 4; k++)
        {
         double y[], a;
         g_force[c][k] = 0;
         g_mom[c][k] = 0;
         if(!CcySeries(c, TFS[k], 200, y))
            continue;
         ForceMom(y, dir, g_force[c][k], g_mom[c][k], a);
         if(k == 1)
            atr15 = a;
         if(k == 2)
           {
            for(int i = 0; i < ArraySize(y); i++)
               y[i] *= dir;
            g_fin[c] = LastDiv(y, true);
            g_top[c] = LastDiv(y, false);
           }
        }
      // repli de l'indice M5 depuis son plus haut des 2 h, en ATR M15
      double y5[];
      g_pull[c] = 0;
      if(atr15 > 0 && CcySeries(c, PERIOD_M5, 26, y5))
        {
         double hi = -1e18;
         for(int i = 0; i < 26; i++)
            hi = MathMax(hi, dir * y5[i]);
         g_pull[c] = (hi - dir * y5[25]) / atr15;
        }
      // incohérences entre UT (état, pas un signal)
      string inc = "";
      for(int k = 0; k < 4; k++)
        {
         if(g_force[c][k] < 0 && g_mom[c][k] < 0)
            inc += (inc != "" ? " · " : "") + TFN[k] + " contre";
         else
            if(g_force[c][k] > 0 && g_mom[c][k] < 0)
               inc += (inc != "" ? " · " : "") + "momentum " + TFN[k] + " faiblit";
            else
               if(g_force[c][k] < 0 && g_mom[c][k] > 0)
                  inc += (inc != "" ? " · " : "") + "reprise " + TFN[k];
        }
      g_inc[c] = (inc == "") ? "aligné" : inc;
      // v1.03 · netteté du mouvement de l'indice (1 h = 12 bougies M5, 3 h = 36)
      double ye[];
      g_er1[c] = -1;
      g_er3[c] = -1;
      if(CcySeries(c, PERIOD_M5, 37, ye))
        {
         g_er1[c] = ErOf(ye, 12);
         g_er3[c] = ErOf(ye, 36);
        }
      // v1.03 · extrêmes de l'indice : jour (M5 depuis 23 h), semaine et mois (H1) · sert à repérer les fausses cassures
      int nb[3];
      nb[0] = (g_d0 > 0) ? iBarShift(g_sym[0], PERIOD_M5, g_d0, false) : -1;
      nb[1] = (g_wkT > 0) ? iBarShift(g_sym[0], PERIOD_H1, g_wkT, false) : -1;
      nb[2] = (g_mnT > 0) ? iBarShift(g_sym[0], PERIOD_H1, g_mnT, false) : -1;
      int cap[3] = {300, 130, 600};
      ENUM_TIMEFRAMES etf[3] = {PERIOD_M5, PERIOD_H1, PERIOD_H1};
      int emin[3] = {5, 60, 60};
      for(int e = 0; e < 3; e++)
        {
         g_hiAge[c][e] = -1;
         g_loAge[c][e] = -1;
         g_hiDist[c][e] = -1;
         g_loDist[c][e] = -1;
         int n = MathMin(nb[e], cap[e]);
         double yx[];
         if(n >= 3 && atr15 > 0 && CcySeries(c, etf[e], n, yx))
            ExtOf(yx, emin[e], atr15, g_hiAge[c][e], g_loAge[c][e], g_hiDist[c][e], g_loDist[c][e]);
        }
     }
  }

void Risk()
  {
   for(int c = 0; c < 8; c++)
     {
      g_signs[c] = 0;
      g_risk[c] = -1;
      if(g_camp[c] == 0)
         continue;
      bool six = (g_camp[c] > 0) ? (g_wins[c] == 6) : (g_wins[c] == 1);
      bool deep = (g_pull[c] > InpDeepAtr);
      int against = (g_camp[c] > 0) ? g_zDn[c] : g_zUp[c];
      bool zones = (against >= InpZonesAgainst);
      int k = (six ? 1 : 0) + (deep ? 1 : 0) + (zones ? 1 : 0) + (g_top[c] ? 1 : 0);
      g_signs[c] = k;
      g_risk[c] = (k == 0) ? 8 : (k == 1 ? 20 : (k == 2 ? 26 : 30));
     }
  }

// v1.08 : n'écrit une variable globale que si sa valeur a changé (des centaines d'écritures toutes les 2 s alourdissaient MT5)
#include <Generic\HashMap.mqh>
CHashMap<string, double> g_gvLast;
void GVS(const string k, const double v)
  {
   double old;
   if(g_gvLast.TryGetValue(k, old) && old == v && GlobalVariableCheck(k))
      return;
   GlobalVariableSet(k, v);
   if(!g_gvLast.TrySetValue(k, v))
      g_gvLast.Add(k, v);
  }

void Publish()
  {
   for(int c = 0; c < 8; c++)
     {
      string b = "FAD_" + CCY[c] + "_";
      GVS(b + "camp", g_camp[c]);
      GVS(b + "wins", g_wins[c]);
      GVS(b + "fin", g_fin[c] ? 1 : 0);
      GVS(b + "top", g_top[c] ? 1 : 0);
      GVS(b + "risk", g_risk[c]);
      GVS(b + "pull", g_pull[c]);
      for(int k = 0; k < 4; k++)
        {
         GVS(b + "f" + TFN[k], g_force[c][k]);
         GVS(b + "m" + TFN[k], g_mom[c][k]);
        }
      // v1.04 (pour Résumé) : variation moyenne du jour
      GVS(b + "avg", g_avg[c]);
      // v1.03
      GVS(b + "wk", g_wkW[c]);
      GVS(b + "wkAvg", g_wkA[c]);
      GVS(b + "mn", g_mnW[c]);
      GVS(b + "mnAvg", g_mnA[c]);
      GVS(b + "er1", g_er1[c]);
      GVS(b + "er3", g_er3[c]);
      string ep[3] = {"d", "w", "m"};
      for(int e = 0; e < 3; e++)
        {
         GVS(b + ep[e] + "HiAge", g_hiAge[c][e]);
         GVS(b + ep[e] + "LoAge", g_loAge[c][e]);
         GVS(b + ep[e] + "HiDist", g_hiDist[c][e]);
         GVS(b + ep[e] + "LoDist", g_loDist[c][e]);
        }
     }
   GVS("FAD_open", g_open ? 1 : 0);
   GVS("FAD_lastq", (double)g_lastQ);
   GVS("FAD_wkYoung", g_wkYoung ? 1 : 0);
   GVS("FAD_mnYoung", g_mnYoung ? 1 : 0);
   for(int p = 0; p < 28; p++)                     // v1.05 : niveaux touchés (j = jour, m = majeur)
     {
      string pb = "FAD_PX" + IntegerToString(p) + "_";
      string ek[2] = {"j", "m"};
      for(int e = 0; e < 2; e++)
        {
         GVS(pb + ek[e] + "dir", g_rxDir[p][e]);
         GVS(pb + ek[e] + "lvl", g_rxLvl[p][e]);
         GVS(pb + ek[e] + "typ", g_rxTyp[p][e]);
         GVS(pb + ek[e] + "age", g_rxAge[p][e]);
         GVS(pb + ek[e] + "px", g_rxPx[p][e]);
        }
     }
   for(int k = 0; k < 8; k++)                      // v1.04 : classement du jour (0 = la plus forte)
      GVS("FAD_rank" + IntegerToString(k), g_rank[k]);
   for(int c = 0; c < 8; c++)                      // v1.10 : rang de la veille et « correction de la veille »
     {
      GVS("FAD_" + CCY[c] + "_yr", g_yRank[c]);
      GVS("FAD_" + CCY[c] + "_yflip", YFlip(c) ? 1 : 0);
     }
   GlobalVariableSet("FAD_beat", (double)TimeLocal());   // v1.04 : battement réel (avance aussi le week-end)
   GVS("FAD_dq_age", g_dqAge);          // v1.06 : qualité du duel et régime
   GVS("FAD_dq_rot", g_dqRot);
   GVS("FAD_dq_score", g_dqScore);
   GVS("FAD_dq_bits", g_dqBits);
   GVS("FAD_dq_gap", g_dqGap);
   GVS("FAD_dq_lead", g_dqLead);
   GVS("FAD_disp_rel", g_dispRel);
   GVS("FAD_disp_trend", g_dispTrend);
   for(int k = 0; k < 4; k++)                      // v1.07 : entrée au plus proche, par case de la grille
     {
      string eb = "FAD_E" + IntegerToString(k) + "_";
      GVS(eb + "p", g_eP[k]);
      GVS(eb + "side", g_eSide[k]);
      GVS(eb + "st", g_eSt[k]);
      GVS(eb + "lvl", g_eLvl[k]);
      GVS(eb + "px", g_ePx[k]);
      GVS(eb + "dist", g_eDist[k]);
      GVS(eb + "s1", g_eStop1[k]);
      GVS(eb + "s15", g_eStop15[k]);
      GVS(eb + "dg", g_eDg[k]);
     }
   GVS("FAD_ver", 107);
   GlobalVariableSet("FAD_time", (double)TimeCurrent());
  }

//==================================================================
//  LIGNES (variation de chaque devise depuis l'ouverture de la journée, en %)
//==================================================================
void SetBuf(const int c, const int i, const double v)
  {
   switch(c)
     {
      case 0: B0[i] = v; break;
      case 1: B1[i] = v; break;
      case 2: B2[i] = v; break;
      case 3: B3[i] = v; break;
      case 4: B4[i] = v; break;
      case 5: B5[i] = v; break;
      case 6: B6[i] = v; break;
      default: B7[i] = v; break;
     }
  }

void FillLines(const int rates_total, const datetime &time[], const int from)
  {
   for(int i = from; i < rates_total; i++)
     {
      if(i < rates_total - InpLineBars)
        {
         for(int c = 0; c < 8; c++)
            SetBuf(c, i, EMPTY_VALUE);
         continue;
        }
      datetime t = time[i] + PeriodSeconds() - 1;
      datetime d0 = DayStart(time[i]);
      double v[8];
      ArrayInitialize(v, 0);
      int okc = 0;
      for(int p = 0; p < 28; p++)
        {
         if(!g_ok[p])
            continue;
         datetime tt = (t < TimeTradeServer()) ? t : TimeTradeServer();
         double now = CloseAt(p, tt), ref = CloseAt(p, d0 - 1);
         if(now <= 0 || ref <= 0)
            continue;
         double ch = (now / ref - 1.0) * 100.0;
         v[g_b[p]] += ch / 7.0;
         v[g_q[p]] -= ch / 7.0;
         okc++;
        }
      for(int c = 0; c < 8; c++)
         SetBuf(c, i, okc >= 24 ? v[c] : EMPTY_VALUE);
     }
  }

//==================================================================
//  TABLEAU
//==================================================================
void Lbl(const string id, const int x, const int y, const string txt, const color col, const string font, const double pt, const ENUM_ANCHOR_POINT anc = ANCHOR_LEFT_UPPER)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px + S(x));
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py + S(y));
   ObjectSetInteger(0, n, OBJPROP_ANCHOR, anc);
   ObjectSetString(0, n, OBJPROP_TEXT, (txt == "") ? " " : txt);   // un texte vide s'afficherait « Label »
   ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, FS(pt));
   ObjectSetInteger(0, n, OBJPROP_COLOR, col);
  }

void Box(const string id, const int x, const int y, const int w, const int h, const color bg, const color bd)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, n, OBJPROP_BORDER_TYPE, BORDER_FLAT);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px + S(x));
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py + S(y));
   ObjectSetInteger(0, n, OBJPROP_XSIZE, S(w));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, S(h));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, n, OBJPROP_COLOR, bd);
  }

string   DhGV(const string k) { return "FA_dh_" + k + "_" + IntegerToString((long)ChartID()); }
void     DhPublish()
  {
   GlobalVariableSet(DhGV("tab"), g_tab == 1 ? 1 : 0);   // v1.12 : l'Historique ne s'affiche que sur son onglet
   GlobalVariableSet(DhGV("x"), g_px);
   GlobalVariableSet(DhGV("y"), g_py + S(30));
   GlobalVariableSet(DhGV("t"), (double)TimeLocal());
  }

// v1.09 : bouton d'onglet (actif = clair)
void TabBtn(const string id, const int x, const int y, const int w, const int h, const string txt, const bool on)
  {
   Button(id, x, y, w, h, txt);
   ObjectSetInteger(0, PFX + id, OBJPROP_BGCOLOR, on ? C'0x2F,0x4A,0x6E' : C_HEAD);
   ObjectSetInteger(0, PFX + id, OBJPROP_COLOR, on ? C_T1 : C_T2);
  }

void Button(const string id, const int x, const int y, const int w, const int h, const string txt)
  {
   string n = PFX + id;
   if(ObjectFind(0, n) < 0)
     {
      ObjectCreate(0, n, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
     }
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, g_px + S(x));
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, g_py + S(y));
   ObjectSetInteger(0, n, OBJPROP_XSIZE, S(w));
   ObjectSetInteger(0, n, OBJPROP_YSIZE, S(h));
   ObjectSetString(0, n, OBJPROP_TEXT, txt);
   ObjectSetString(0, n, OBJPROP_FONT, FONTB);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, FS(7));
   ObjectSetInteger(0, n, OBJPROP_BGCOLOR, C_HEAD);
   ObjectSetInteger(0, n, OBJPROP_COLOR, C_T1);
   ObjectSetInteger(0, n, OBJPROP_BORDER_COLOR, C_LINE);
   ObjectSetInteger(0, n, OBJPROP_STATE, false);
  }


//==================================================================
//  v1.12 · DUEL DE SESSION (onglet SESSION)
//  Le même duel que celui du jour, mais remis à zéro à l'ouverture de chaque session :
//  Tokyo (ouverture du jour, 23 h), Londres (9 h), New York (14 h 30), heures du Bénin.
//  Outil de lecture : qui bouge MAINTENANT. Le trade se décide sur le duel du jour
//  (test 12 mois : le duel de session tradé seul n'a pas d'avantage, le duel d'ouverture oui).
//==================================================================
string   SES_NM[3] = {"Tokyo", "Londres", "New York"};
int      g_sWins[8];
double   g_sAvg[8];
int      g_sRank[8];
int      g_sCur = 0;                   // session en cours (0 Tokyo, 1 Londres, 2 New York)
datetime g_sStart[3];                  // ouverture de chaque session du jour (heure serveur)
bool     g_sOk = false;
// historique du jour, par session
int      g_shS1[3], g_shW1[3], g_shDs[3], g_shDw[3], g_shDe1[3], g_shDe8[3];
bool     g_shOn[3];

// ouverture de chaque session de la journée de référence
void SessionStarts()
  {
   datetime d0 = g_d0;                          // = 23 h du Bénin
   int offL = ((InpLondonH - InpDayStartHour + 24) % 24) * 3600 + InpLondonM * 60;
   int offN = ((InpNYH - InpDayStartHour + 24) % 24) * 3600 + InpNYM * 60;
   g_sStart[0] = d0;
   g_sStart[1] = d0 + offL;
   g_sStart[2] = d0 + offN;
  }

// duel entre deux instants (ref = clôture juste avant t0 ; t1 = 0 → prix actuel)
void DuelBetween(const datetime t0, const datetime t1, int &w[], double &a[], int &ord[])
  {
   double pc[28];
   bool has[28];
   for(int p = 0; p < 28; p++)
     {
      pc[p] = 0;
      has[p] = g_ok[p];
      if(!g_ok[p])
         continue;
      double ref = CloseAt(p, t0 - 1), now = 0;
      if(t1 > 0)
         now = CloseAt(p, t1);
      else
        {
         MqlTick t;
         if(SymbolInfoTick(g_sym[p], t))
            now = t.bid;
        }
      if(ref > 0 && now > 0)
         pc[p] = (now / ref - 1.0) * 100.0;
     }
   int used = 0;
   DuelFrom(pc, has, w, a, used);
   for(int c = 0; c < 8; c++)
      ord[c] = c;
   for(int x = 0; x < 8; x++)
      for(int y = x + 1; y < 8; y++)
         if(w[ord[y]] > w[ord[x]] || (w[ord[y]] == w[ord[x]] && a[ord[y]] > a[ord[x]]))
           {
            int tt = ord[x];
            ord[x] = ord[y];
            ord[y] = tt;
           }
  }

void ComputeSession()
  {
   SessionStarts();
   datetime now = g_open ? TimeTradeServer() : g_lastQ;
   g_sCur = 0;
   for(int s = 2; s >= 0; s--)
      if(now >= g_sStart[s])
        {
         g_sCur = s;
         break;
        }
   DuelBetween(g_sStart[g_sCur], g_open ? 0 : g_lastQ, g_sWins, g_sAvg, g_sRank);
   g_sOk = true;
   // historique du jour : pour chaque session commencée, son 1×1 et ce qu'est devenu le 1×1 du jour
   for(int s = 0; s < 3; s++)
     {
      g_shOn[s] = (s <= g_sCur);
      if(!g_shOn[s])
         continue;
      datetime te = (s < g_sCur) ? g_sStart[s + 1] : (g_open ? 0 : g_lastQ);
      int w[8], o[8];
      double a[8];
      if(s == g_sCur)
        {
         ArrayCopy(o, g_sRank);
        }
      else
         DuelBetween(g_sStart[s], te, w, a, o);
      g_shS1[s] = o[0];
      g_shW1[s] = o[7];
      // 1×1 du jour au début et à la fin de la session
      int s1, w1;
      datetime dd;
      double disp;
      RankAt(g_sStart[s] + 300, s1, w1, dd, disp);
      g_shDs[s] = s1;
      g_shDw[s] = w1;
      if(s < g_sCur)
         RankAt(te, s1, w1, dd, disp);
      else
        {
         s1 = g_rank[0];
         w1 = g_rank[7];
        }
      g_shDe1[s] = s1;
      g_shDe8[s] = w1;
     }
   // publication (pour les autres outils)
   GlobalVariableSet("FAD_S_cur", g_sCur);
   GlobalVariableSet("FAD_S_start", (double)g_sStart[g_sCur]);
   for(int c = 0; c < 8; c++)
     {
      GlobalVariableSet("FAD_S_" + CCY[c] + "_wins", g_sWins[c]);
      GlobalVariableSet("FAD_S_" + CCY[c] + "_avg", g_sAvg[c]);
     }
  }

string PairTxt(const int s, const int w)
  {
   int side = 0;
   int p = PairOfCcy(s, w, side);
   if(p < 0)
      return CCY[s] + "/" + CCY[w];
   return PN[p] + (side > 0 ? " achat" : " vente");
  }

string Dur(const long sec)
  {
   long m = sec / 60;
   return (m >= 60 ? IntegerToString(m / 60) + " h " : "") + IntegerToString(m % 60) + " min";
  }

void DrawSession()
  {
   int W = PANEL_W, x0 = 10;
   int H = 30 + 40 + 22 + 8 * 20 + 26 + 3 * 18 + 40;
   Box("bg", 0, 0, W, H, C_BG, C_LINE);
   int y = 34;
   datetime now = g_open ? TimeTradeServer() : g_lastQ;
   string sh = SES_NM[g_sCur] + " depuis " + TimeToString(g_sStart[g_sCur] - (TimeTradeServer() - TimeGMT()) + InpBeninOffset * 3600, TIME_MINUTES)
               + " (" + Dur((long)(now - g_sStart[g_sCur])) + ")";
   Lbl("s_t1", x0, y, "SESSION : " + sh, C_T1, FONTB, 9);
   int s1 = g_sRank[0], w1 = g_sRank[7];
   bool net = (g_sWins[s1] >= 6 && g_sWins[w1] <= 1);
   Lbl("s_t2", x0, y + 18, "1×1 de session : " + PairTxt(s1, w1) + (net ? " (net)" : " (pas net)"), net ? C_T1 : C_T2, FONT, 8);
   Lbl("s_t3", 430, y + 18, "1×1 du jour : " + PairTxt(g_rank[0], g_rank[7]), C_T2, FONT, 8);
   y += 42;
   int cx[7] = {10, 70, 130, 210, 290, 350, 430};
   Lbl("s_h0", cx[0], y, "Devise", C_T3, FONT, 7);
   Lbl("s_h1", cx[1], y, "Session", C_T3, FONT, 7);
   Lbl("s_h2", cx[2], y, "% session", C_T3, FONT, 7);
   Lbl("s_h3", cx[3], y, "Rang jour", C_T3, FONT, 7);
   Lbl("s_h4", cx[4], y, "Jour", C_T3, FONT, 7);
   Lbl("s_h5", cx[5], y, "% jour", C_T3, FONT, 7);
   Lbl("s_h6", cx[6], y, "Lecture", C_T3, FONT, 7);
   y += 20;
   for(int k = 0; k < 8; k++)
     {
      int c = g_sRank[k];
      string id = "s_r" + IntegerToString(k);
      int sc = (g_sWins[c] >= 6) ? 1 : (g_sWins[c] <= 1 ? -1 : 0);
      color cc = sc > 0 ? C_BULL : (sc < 0 ? C_BEAR : C_T2);
      int dr = 0;
      for(int q = 0; q < 8; q++)
         if(g_rank[q] == c)
            dr = q + 1;
      Lbl(id + "c", cx[0], y, CCY[c], cc, FONTB, 9);
      Lbl(id + "w", cx[1], y, IntegerToString(g_sWins[c]) + "/7", cc, FONTB, 8);
      Lbl(id + "p", cx[2], y, DoubleToString(g_sAvg[c], 2), g_sAvg[c] >= 0 ? C_BULL : C_BEAR, FONT, 8);
      Lbl(id + "d", cx[3], y, "n°" + IntegerToString(dr), C_T2, FONT, 8);
      Lbl(id + "j", cx[4], y, IntegerToString(g_wins[c]) + "/7", g_camp[c] > 0 ? C_BULL : (g_camp[c] < 0 ? C_BEAR : C_T2), FONT, 8);
      Lbl(id + "q", cx[5], y, DoubleToString(g_avg[c], 2), g_avg[c] >= 0 ? C_BULL : C_BEAR, FONT, 8);
      // lecture : la session va-t-elle dans le sens du jour ?
      string rd = "";
      color rc = C_T3;
      if(g_camp[c] > 0 && sc < 0)
        {
         rd = "forte du jour, recule cette session";
         rc = C_WARN;
        }
      else if(g_camp[c] < 0 && sc > 0)
        {
         rd = "faible du jour, remonte cette session";
         rc = C_WARN;
        }
      else if(g_camp[c] == 0 && sc != 0)
        {
         rd = sc > 0 ? "démarre à la hausse cette session" : "démarre à la baisse cette session";
         rc = sc > 0 ? C_BULL : C_BEAR;
        }
      else if(g_camp[c] != 0 && sc == g_camp[c])
         rd = "confirme le jour";
      Lbl(id + "l", cx[6], y, rd, rc, FONT, 8);
      y += 20;
     }
   y += 6;
   Lbl("s_hh", x0, y, "HISTORIQUE DU JOUR PAR SESSION", C_T3, FONTB, 7);
   y += 18;
   for(int s = 0; s < 3; s++)
     {
      string id = "s_x" + IntegerToString(s);
      if(!g_shOn[s])
        {
         Lbl(id, x0, y, SES_NM[s] + " : pas encore ouverte", C_T3, FONT, 8);
         y += 18;
         continue;
        }
      bool held = (g_shDs[s] == g_shDe1[s] && g_shDw[s] == g_shDe8[s]);
      string a = SES_NM[s] + " : " + CCY[g_shS1[s]] + " mène, " + CCY[g_shW1[s]] + " ferme";
      string b = "1×1 du jour " + PairTxt(g_shDs[s], g_shDw[s]) + (held ? " : tenu" : " → " + PairTxt(g_shDe1[s], g_shDe8[s]));
      Lbl(id, x0, y, a, C_T1, FONT, 8);
      Lbl(id + "b", 330, y, b, held ? C_BULL : C_WARN, FONT, 8);
      y += 18;
     }
   y += 6;
   Lbl("s_f1", x0, y, "Duel de session = qui bouge maintenant (outil de lecture).", C_T3, FONT, 7);
   Lbl("s_f2", x0, y + 14, "Le trade se décide sur le duel du jour (test 12 mois).", C_T3, FONT, 7);
  }

string Sym3(const int v) { return v > 0 ? "+" : (v < 0 ? "-" : "~"); }
color  Col3(const int v) { return v > 0 ? C_BULL : (v < 0 ? C_BEAR : C_T3); }

void DrawPanel()
  {
   if(!InpShowPanel)
      return;
   int W = PANEL_W, x0 = 10;
   bool hdrOnly = (g_collapsed || g_tab == 1);          // v1.09 : onglet HISTORIQUE = en-tête seulement
   int H = hdrOnly ? 30 : 30 + 22 + 8 * 20 + 56;
   Box("bg", 0, 0, W, H, C_BG, C_LINE);
   Box("hd", 0, 0, W, 26, C_HEAD, C_LINE);
   if(g_open)
      Lbl("ti", x0, 6, "FOREXAVERAGE · DEVISES · glisser ici", C_T2, FONTB, 8);   // MT5 : 63 caractères max par texte
   else
      Lbl("ti", x0, 6, "DEVISES · MARCHÉ FERMÉ · " + TimeToString(g_lastQ, TIME_DATE | TIME_MINUTES), C_WARN, FONTB, 8);
   TabBtn("tb2", W - 374, 4, 70, 18, "SESSION", g_tab == 2);   // v1.12
   TabBtn("tb0", W - 300, 4, 70, 18, "DUEL", g_tab == 0);
   TabBtn("tb1", W - 226, 4, 100, 18, "HISTORIQUE", g_tab == 1);
   Button("am", W - 96, 4, 26, 18, "A-");
   Button("ap", W - 66, 4, 26, 18, "A+");
   Button("col", W - 34, 4, 24, 18, g_collapsed ? "+" : "-");
   DhPublish();
   if(!hdrOnly && g_tab == 2)                         // v1.12 : onglet SESSION
     {
      DrawSession();
      return;
     }
   if(hdrOnly)
     {
      ObjectsDeleteAll(0, PFX + "r");
      ObjectsDeleteAll(0, PFX + "h_");
      ObjectsDeleteAll(0, PFX + "ft");
      return;
     }
   int y = 32;
   //            Dev Duel Sem Mois %j  Force Mom  Fin  Ret  ER   État
   int cx[11] = {10, 58, 100, 140, 180, 232, 322, 404, 486, 590, 660};
   Lbl("h_0", cx[0], y, "Devise", C_T3, FONT, 7);
   Lbl("h_1", cx[1], y, "Duel", C_T3, FONT, 7);
   Lbl("h_8", cx[2], y, g_wkYoung ? "Sem.*" : "Sem.", g_wkYoung ? C_WARN : C_T3, FONT, 7);
   Lbl("h_9", cx[3], y, g_mnYoung ? "Mois*" : "Mois", g_mnYoung ? C_WARN : C_T3, FONT, 7);
   Lbl("h_2", cx[4], y, "% jour", C_T3, FONT, 7);
   Lbl("h_3", cx[5], y, "Force M5 M15 H1 H4", C_T3, FONT, 7);
   Lbl("h_4", cx[6], y, "Momentum", C_T3, FONT, 7);
   Lbl("h_5", cx[7], y, "Fin corr. H1", C_T3, FONT, 7);
   Lbl("h_6", cx[8], y, "Retournement 2 h", C_T3, FONT, 7);
   Lbl("h_a", cx[9], y, "ER 1h / 3h", C_T3, FONT, 7);
   Lbl("h_7", cx[10], y, "État des UT (pas un signal)", C_T3, FONT, 7);
   y += 20;
   for(int k = 0; k < 8; k++)
     {
      int c = g_rank[k];
      string id = "r" + IntegerToString(k);
      color cc = (g_camp[c] > 0) ? C_BULL : (g_camp[c] < 0 ? C_BEAR : C_T2);
      // v1.10 : 1re ou 8e de la veille entre parenthèses ; orange si elle a changé de camp (correction)
      bool yx = (g_yRank[c] == 1 || g_yRank[c] == 8);
      Lbl(id + "c", cx[0], y, yx ? "(" + CCY[c] + ")" : CCY[c], cc, FONTB, 9);   // v1.11 : plus d'orange (règle non confirmée)
      Lbl(id + "w", cx[1], y, IntegerToString(g_wins[c]) + "/7", cc, FONTB, 8);
      // v1.03 · semaine et mois : vert ≥ 6/7, rouge ≤ 1/7, gris entre les deux, « — » si l'historique manque
      int ww = g_wkW[c], mw = g_mnW[c];
      Lbl(id + "k", cx[2], y, ww < 0 ? "—" : IntegerToString(ww) + "/7", ww < 0 ? C_T3 : (ww >= 6 ? C_BULL : (ww <= 1 ? C_BEAR : C_T2)), FONT, 8);
      Lbl(id + "o", cx[3], y, mw < 0 ? "—" : IntegerToString(mw) + "/7", mw < 0 ? C_T3 : (mw >= 6 ? C_BULL : (mw <= 1 ? C_BEAR : C_T2)), FONT, 8);
      Lbl(id + "p", cx[4], y, DoubleToString(g_avg[c], 2), g_avg[c] >= 0 ? C_BULL : C_BEAR, FONT, 8);
      for(int t = 0; t < 4; t++)
        {
         Lbl(id + "f" + IntegerToString(t), cx[5] + t * 20, y, Sym3(g_force[c][t]), Col3(g_force[c][t]), FONTB, 9);
         Lbl(id + "m" + IntegerToString(t), cx[6] + t * 20, y, Sym3(g_mom[c][t]), Col3(g_mom[c][t]), FONTB, 9);
        }
      if(g_camp[c] == 0)
        {
         Lbl(id + "n", cx[7], y, "—", C_T3, FONT, 8);
         Lbl(id + "r", cx[8], y, "hors camp", C_T3, FONT, 8);
        }
      else
        {
         Lbl(id + "n", cx[7], y, g_fin[c] ? "OUI → 60 %" : "non", g_fin[c] ? C_BULL : C_T3, g_fin[c] ? FONTB : FONT, 8);
         color rc = (g_risk[c] >= 26) ? C_BEAR : (g_risk[c] >= 20 ? C_WARN : C_BULL);
         Lbl(id + "r", cx[8], y, IntegerToString(g_risk[c]) + " % · " + IntegerToString(g_signs[c]) + " signe" + (g_signs[c] > 1 ? "s" : ""), rc, FONTB, 8);
        }
      string er = (g_er1[c] < 0 || g_er3[c] < 0) ? "—" : DoubleToString(g_er1[c], 2) + " / " + DoubleToString(g_er3[c], 2);
      Lbl(id + "e", cx[9], y, er, C_T2, FONT, 8);
      string inc = g_inc[c];
      if(StringLen(inc) > 30)
         inc = StringSubstr(inc, 0, 29) + "…";
      Lbl(id + "i", cx[10], y, inc, C_T3, FONT, 7);
      y += 20;
     }
   y += 4;
   // v1.03 : MT5 coupe tout texte au-delà de 63 caractères → légende en lignes courtes, sur deux colonnes
   Lbl("ft1", x0, y, "Force / momentum : + pour le camp, - contre, ~ neutre.", C_T3, FONT, 7);
   Lbl("ft2", x0, y + 14, "Fin de correction H1 → 60 % de continuation (test 12 mois).", C_T3, FONT, 7);
   Lbl("ft3", x0, y + 28, "Retournement 2 h : 8/20/26/30 % selon 0/1/2/3+ signes.", C_T3, FONT, 7);
   Lbl("ft4", 430, y, "Sem. / Mois : duel depuis la clôture précédente.", C_T3, FONT, 7);
   Lbl("ft5", 430, y + 14, "* = encore mou (lundi avant 09h, 3 premiers jours du mois).", C_T3, FONT, 7);
   Lbl("ft6", 430, y + 28, "ER : netteté du mouvement, 0 à 1 (information).", C_T3, FONT, 7);
  }

//==================================================================
//  CYCLE
//==================================================================
void RunAll(const bool force)
  {
   ComputeDuel();
   ComputeSession();                                   // v1.12
   datetime key = iTime(g_sym[0], PERIOD_M5, 0);
   if(force || key != g_heavyKey)
     {
      Heavy();
      g_heavyKey = key;
     }
   Risk();
   DuelQuality();                                      // v1.06
   EntryWatch();                                       // v1.07
   Publish();
   DrawPanel();
   ChartRedraw();
  }

int OnInit()
  {
   SetIndexBuffer(0, B0, INDICATOR_DATA);
   SetIndexBuffer(1, B1, INDICATOR_DATA);
   SetIndexBuffer(2, B2, INDICATOR_DATA);
   SetIndexBuffer(3, B3, INDICATOR_DATA);
   SetIndexBuffer(4, B4, INDICATOR_DATA);
   SetIndexBuffer(5, B5, INDICATOR_DATA);
   SetIndexBuffer(6, B6, INDICATOR_DATA);
   SetIndexBuffer(7, B7, INDICATOR_DATA);
   for(int i = 0; i < 8; i++)
     {
      PlotIndexSetDouble(i, PLOT_EMPTY_VALUE, EMPTY_VALUE);
      if(!InpCurves)
         PlotIndexSetInteger(i, PLOT_DRAW_TYPE, DRAW_NONE);   // v1.03 : courbes masquées
     }
   if(!InpCurves)
      IndicatorSetInteger(INDICATOR_HEIGHT, 24);              // v1.03 : fenêtre du bas réduite à une fine bande
   for(int p = 0; p < 28; p++)
      for(int e = 0; e < 2; e++)
        {
         g_rxDir[p][e] = 0;
         g_rxLvl[p][e] = -1;
         g_rxTyp[p][e] = 0;
         g_rxAge[p][e] = -1;
         g_rxPx[p][e] = 0;
        }
   for(int c = 0; c < 8; c++)
     {
      g_wkW[c] = -1;
      g_mnW[c] = -1;
      g_wkA[c] = 0;
      g_mnA[c] = 0;
      g_er1[c] = -1;
      g_er3[c] = -1;
      for(int e = 0; e < 3; e++)
        {
         g_hiAge[c][e] = -1;
         g_loAge[c][e] = -1;
         g_hiDist[c][e] = -1;
         g_loDist[c][e] = -1;
        }
     }
   IndicatorSetString(INDICATOR_SHORTNAME, "ForexAverage Devises (% depuis 23 h)");
   IndicatorSetInteger(INDICATOR_DIGITS, 2);
   int okn = 0;
   for(int p = 0; p < 28; p++)
     {
      g_sym[p] = Resolve(PN[p]);
      g_ok[p] = (g_sym[p] != "");
      g_b[p] = CcyIndex(StringSubstr(PN[p], 0, 3));
      g_q[p] = CcyIndex(StringSubstr(PN[p], 3, 3));
      if(g_ok[p])
         okn++;
     }
   if(okn < 28)
      Print("Devises : ", okn, " paires trouvées sur 28 (vérifier le préfixe / suffixe)");
   string gv = "FAD_sca_" + IntegerToString((long)ChartID());
   if(GlobalVariableCheck(gv))
      g_scaleAdj = (int)GlobalVariableGet(gv);
   else if(GlobalVariableCheck("FAD_sca_last"))
      g_scaleAdj = (int)GlobalVariableGet("FAD_sca_last");
   long dpi = TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   g_k = (dpi > 96 ? dpi / 96.0 : 1.0) * MathMax(50, MathMin(200, InpPanelScale + g_scaleAdj)) / 100.0;
   for(int c = 0; c < 8; c++)
     {
      g_fin[c] = false;
      g_top[c] = false;
      g_inc[c] = "";
      g_risk[c] = -1;
      for(int k = 0; k < 4; k++)
        {
         g_force[c][k] = 0;
         g_mom[c][k] = 0;
        }
     }
   g_px = InpPanelX;
   g_py = InpPanelY;
   if(GlobalVariableCheck(PosGV("x")))
     {
      g_px = (int)GlobalVariableGet(PosGV("x"));
      g_py = (int)GlobalVariableGet(PosGV("y"));
     }
   else if(GlobalVariableCheck("FAD_last_x"))
     {
      g_px = (int)GlobalVariableGet("FAD_last_x");   // v1.02 : nouveau graphique = dernière mise en page
      g_py = (int)GlobalVariableGet("FAD_last_y");
     }
   if(GlobalVariableCheck(PosGV("col")))
      g_collapsed = (GlobalVariableGet(PosGV("col")) > 0.5);
   if(GlobalVariableCheck(PosGV("tab")))
      g_tab = (int)MathMax(0, MathMin(2, MathRound(GlobalVariableGet(PosGV("tab")))));
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
   EventSetTimer(2);
   RunAll(true);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, PFX);
   ChartRedraw();
  }

void OnTimer() { RunAll(false); }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[], const double &open[],
                const double &high[], const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
  {
   int from = (prev_calculated <= 0) ? 0 : MathMax(0, prev_calculated - 2);
   if(!InpCurves)                       // v1.03 : courbes masquées, rien à calculer
     {
      for(int i = from; i < rates_total; i++)
         for(int c = 0; c < 8; c++)
            SetBuf(c, i, EMPTY_VALUE);
      return rates_total;
     }
   FillLines(rates_total, time, from);
   return rates_total;
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   // v1.01 : déplacer le tableau en le tenant par son en-tête
   if(id == CHARTEVENT_MOUSE_MOVE)
     {
      int mx = (int)lparam, my = (int)dparam;
      bool down = (((uint)StringToInteger(sparam)) & 1) == 1;
      if(down && !g_drag)
        {
         if(mx >= g_px && mx <= g_px + S(PANEL_W - 104) && my >= g_py && my <= g_py + S(26))
           {
            g_drag = true;
            g_dx = mx - g_px;
            g_dy = my - g_py;
            ChartSetInteger(0, CHART_MOUSE_SCROLL, false);
           }
        }
      else if(down && g_drag)
        {
         g_px = MathMax(0, mx - g_dx);
         g_py = MathMax(0, my - g_dy);
         DrawPanel();
         if(g_tab == 1)
            EventChartCustom(0, 7701, 1, 0, "");   // v1.09 : l'Historique suit le déplacement
         ChartRedraw();
        }
      else if(!down && g_drag)
        {
         g_drag = false;
         ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
         GlobalVariableSet(PosGV("x"), g_px);
         GlobalVariableSet(PosGV("y"), g_py);
         GlobalVariableSet("FAD_last_x", g_px);
         GlobalVariableSet("FAD_last_y", g_py);
        }
      return;
     }
   if(id != CHARTEVENT_OBJECT_CLICK || StringFind(sparam, PFX) != 0)
      return;
   string o = StringSubstr(sparam, StringLen(PFX));
   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   if(o == "col")
     {
      g_collapsed = !g_collapsed;
      GlobalVariableSet(PosGV("col"), g_collapsed ? 1 : 0);
     }
   else if(o == "tb0" || o == "tb1" || o == "tb2")   // v1.09 : onglets · v1.12 : SESSION
     {
      g_tab = (o == "tb1") ? 1 : (o == "tb2" ? 2 : 0);
      if(g_tab >= 1)
         g_collapsed = false;
      GlobalVariableSet(PosGV("tab"), g_tab);
      DhPublish();
      EventChartCustom(0, 7701, g_tab == 1 ? 1 : 0, 0, "");  // l'Historique bascule tout de suite
     }
   else if(o == "am" || o == "ap")
     {
      g_scaleAdj = (int)MathMax(-50, MathMin(100, g_scaleAdj + (o == "ap" ? 10 : -10)));
      GlobalVariableSet("FAD_sca_" + IntegerToString((long)ChartID()), g_scaleAdj);
      GlobalVariableSet("FAD_sca_last", g_scaleAdj);
      long dpi = TerminalInfoInteger(TERMINAL_SCREEN_DPI);
      g_k = (dpi > 96 ? dpi / 96.0 : 1.0) * MathMax(50, MathMin(200, InpPanelScale + g_scaleAdj)) / 100.0;
     }
   else
      return;
   ObjectsDeleteAll(0, PFX);
   DrawPanel();
   ChartRedraw();
  }
//+------------------------------------------------------------------+
