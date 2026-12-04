//+------------------------------------------------------------------+
//|                                    ForexAverage_Fondamental.mq5  |
//|  Outil fondamental en direct sur les 8 devises, relié au         |
//|  calendrier économique de MT5 et aux symboles du courtier.       |
//|  1. Surprises normalisées (réel − prévu, en écarts habituels)    |
//|  2. Impact appris : réaction mesurée de chaque devise à chaque   |
//|     annonce sur l'historique (bougies M15)                       |
//|  3. Banques centrales : taux, dernière décision, prochaine       |
//|  4. Direct : agenda, scénarios chiffrés, annonce publiée, alertes|
//|  5. Climat de marché : indices, dollar, or, pétrole, cuivre…     |
//|  Interprétation selon des règles classiques, pas une prévision.  |
//|  Indicateur d'observation : il ne passe aucun ordre.             |
//+------------------------------------------------------------------+
#property copyright "Forex Average LLC"
#property version   "1.00"
#property description "Fondamental en direct sur les 8 devises : calendrier MT5, impact appris, banques centrales, climat de marché."
#property description "Interprétation selon des règles classiques, pas une prévision. Observation seulement : aucun ordre."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

#include <Generic\HashMap.mqh>

enum ENUM_SRV_OFFSET
  {
   SRV_EET_US = 0,   // GMT+2 l'hiver, GMT+3 l'été (la plupart des courtiers)
   SRV_AUTO   = 1,   // Automatique (heure du serveur − heure GMT)
   SRV_MANUAL = 2    // Décalage fixe saisi ci-dessous
  };

input group "=== Symboles et heure ==="
input string          InpSymbolPrefix = "";          // Préfixe des symboles du courtier
input string          InpSymbolSuffix = "";          // Suffixe des symboles (vide = détection auto)
input ENUM_SRV_OFFSET InpSrvOffset    = SRV_EET_US;  // Décalage GMT du serveur
input int             InpSrvGmtHours  = 2;           // Décalage fixe en heures (si « manuel »)

input group "=== Calendrier ==="
input int    InpScoreDays   = 45;    // Publications prises en compte dans le score (jours)
input int    InpHistDays    = 730;   // Historique pour l'écart habituel et l'impact appris (jours)
input ENUM_CALENDAR_EVENT_IMPORTANCE InpMinImp = CALENDAR_IMPORTANCE_MODERATE; // Importance minimale suivie
input int    InpReactMin    = 60;    // Impact appris : réaction mesurée sur (minutes)
input int    InpAgendaHours = 24;    // Agenda : heures à venir
input double InpScoreScale  = 0.30;  // Échelle du score (plus petit = scores plus marqués)
input int    InpReloadHours = 6;     // Relecture complète du calendrier toutes les (heures)

input group "=== Climat de marché ==="
input bool   InpClimate     = true;  // Lire les indices, le dollar, l'or, le pétrole, le cuivre du courtier

input group "=== Alertes ==="
input bool   InpAlertOn       = true;       // Alertes (cartes sur le graphique)
input int    InpAlertBefore   = 15;         // Prévenir avant une annonce forte (minutes)
input bool   InpAlertRelease  = true;       // Alerter à la publication d'une annonce forte
input bool   InpAlertDuelOnly = true;       // Seulement pour les 1re, 2e, 7e et 8e devises du duel
input string InpSound         = "news.wav"; // Son (vide = aucun)
input int    InpToastSec      = 0;          // Fermer la carte après (secondes, 0 = au clic)
input bool   InpAlertPush     = false;      // Notification sur le téléphone

input group "=== Affichage ==="
input int    InpPanelX     = 12;     // Position X
input int    InpPanelY     = 30;     // Position Y
input int    InpPanelScale = 100;    // Taille du panneau en %
input int    InpTextFix    = 0;      // Mesure des textes en % (0 = automatique selon l'écran)

//==================================================================
//  COULEURS ET POLICES
//==================================================================
//  COULEURS ET POLICES (mêmes que Pivots)
//==================================================================
#define C_BG         C'0x0F,0x13,0x1A'
#define C_HEAD       C'0x15,0x1A,0x22'
#define C_LINE       C'0x26,0x2D,0x38'
#define C_CTL        C'0x2F,0x37,0x44'
#define C_CELL       C'0x1A,0x20,0x2A'
#define C_T1         C'0xE8,0xEC,0xF2'
#define C_T2         C'0x9A,0xA4,0xB2'
#define C_T3         C'0x7A,0x84,0x94'
#define C_T4         C'0x4A,0x52,0x60'
#define C_BULL       C'0x22,0xC3,0x8E'
#define C_BULL_BG    C'0x0F,0x2E,0x24'
#define C_BULL_BD    C'0x1F,0x5C,0x47'
#define C_BEAR       C'0xFF,0x5C,0x5C'
#define C_BEAR_BG    C'0x3A,0x15,0x17'
#define C_BEAR_BD    C'0x6B,0x2A,0x2C'
#define C_WARN       C'0xF2,0xB3,0x3D'
#define C_WARN_BG    C'0x3A,0x2C,0x0E'

#define FONT_TXT   "Segoe UI"
#define FONT_BOLD  "Segoe UI Semibold"
#define FONT_NUM   "Consolas"
#define FONT_SYM   "Segoe UI Symbol"

#define PFX   "FAF_"
#define TPFX  "FAFT_"
#define PW    640
#define XL    12
#define XR    628

string CCY[8] = {"EUR","GBP","AUD","NZD","USD","CAD","CHF","JPY"};
struct PairInfo
  {
   string name;
   string sym;
   int    b;
   int    q;
   bool   exists;
  };
PairInfo g_p[28];
int      g_pi[8][8];
string   g_prefix = "", g_suffix = "";
int      g_cp = -1;
double   g_k = 1.0, g_dpiK = 1.0;
int      g_px = 0, g_py = 0;
bool     g_drag = false, g_prevLeft = false;
int      g_dX = 0, g_dY = 0;
datetime g_toastT = 0;

//==================================================================
//  OUTILS
//==================================================================
string Num(double v, int digits)
  {
   string s = DoubleToString(v, digits);
   StringReplace(s, ".", ",");
   return s;
  }
string SNum(double v, int digits) { return (v > 0 ? "+" : "") + Num(v, digits); }

double PipOf(const string sym)
  {
   int dg = (int)SymbolInfoInteger(sym, SYMBOL_DIGITS);
   double pt = SymbolInfoDouble(sym, SYMBOL_POINT);
   return (dg == 3 || dg == 5) ? pt * 10.0 : pt;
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

int Dow(datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return d.day_of_week;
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

// x/7 et classement (même moteur que Pivots, Gate et Historique)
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

// clôture de la paire p à la bougie M5 qui commence à t (ou la précédente)

//  PANNEAU (objets mis en cache : on n'envoie au graphique que ce qui change)
//==================================================================
string   g_objName[];
int      g_objRX[], g_objRY[];
bool     g_objUsed[], g_objHidden[];
long     g_oI[];
string   g_oS[];
int      g_objN = 0;
bool     g_dirty = false;
CHashMap<string, int> g_objMap;
#define OI_N 9
#define OS_N 2

void SetBgH(const int h);

int S(const int v) { return (int)MathRound(v * g_k); }
int F(const double pt) { return (int)MathMax(5, MathRound(pt * InpPanelScale / 100.0)); }

int TW(const string txt, const string font, const int pt)
  {
   uint w = 0, h = 0;
   TextSetFont(font, -F(pt) * 10);
   TextGetSize(txt, w, h);
   return (int)MathCeil((double)w * g_dpiK / g_k);
  }

string Fit(string txt, const string font, const int pt, const int maxW)
  {
   if(TW(txt, font, pt) <= maxW)
      return txt;
   while(StringLen(txt) > 4 && TW(txt + "…", font, pt) > maxW)
      txt = StringSubstr(txt, 0, StringLen(txt) - 1);
   return txt + "…";
  }

int Reg(const string n, const ENUM_OBJECT type)
  {
   int i;
   if(g_objMap.TryGetValue(n, i))
      return i;
   i = g_objN++;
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
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, type, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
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

void Place(const int i, const int x, const int y)
  {
   g_objUsed[i] = true;
   g_objRX[i] = S(x);
   g_objRY[i] = S(y);
   SI(i, 0, OBJPROP_XDISTANCE, g_px + g_objRX[i]);
   SI(i, 1, OBJPROP_YDISTANCE, g_py + g_objRY[i]);
   if(g_objHidden[i])
     {
      ObjectSetInteger(0, g_objName[i], OBJPROP_TIMEFRAMES, OBJ_ALL_PERIODS);
      g_objHidden[i] = false;
      g_dirty = true;
     }
  }

void Rect(const string id, const int x, const int y, const int w, const int h, const color bg, const color bd)
  {
   int i = Reg(PFX + id, OBJ_RECTANGLE_LABEL);
   Place(i, x, y);
   SI(i, 2, OBJPROP_XSIZE, MathMax(1, S(w)));
   SI(i, 3, OBJPROP_YSIZE, MathMax(1, S(h)));
   SI(i, 4, OBJPROP_BGCOLOR, bg);
   SI(i, 5, OBJPROP_COLOR, bd);
  }

void Text(const string id, const int x, const int y, string txt, const color c, const string font, const int pt,
          const ENUM_ANCHOR_POINT anchor = ANCHOR_LEFT_UPPER)
  {
   int i = Reg(PFX + id, OBJ_LABEL);
   if(txt == "")
      txt = " ";
   Place(i, x, y);
   SI(i, 8, OBJPROP_ANCHOR, anchor);
   SS(i, 0, OBJPROP_TEXT, txt);
   SS(i, 1, OBJPROP_FONT, font);
   SI(i, 7, OBJPROP_FONTSIZE, F(pt));
   SI(i, 5, OBJPROP_COLOR, c);
  }

void Btn(const string id, const int x, const int y, const int w, const int h, const string txt)
  {
   int i = Reg(PFX + id, OBJ_BUTTON);
   Place(i, x, y);
   SI(i, 2, OBJPROP_XSIZE, S(w));
   SI(i, 3, OBJPROP_YSIZE, S(h));
   SS(i, 0, OBJPROP_TEXT, txt);
   SS(i, 1, OBJPROP_FONT, FONT_TXT);
   SI(i, 7, OBJPROP_FONTSIZE, F(8));
   SI(i, 4, OBJPROP_BGCOLOR, C_CTL);
   SI(i, 5, OBJPROP_COLOR, C_T1);
   SI(i, 6, OBJPROP_BORDER_COLOR, C_LINE);
  }

// texte sur plusieurs lignes, coupé aux mots ; renvoie la hauteur utilisée
int Wrap(const string id, const int x, const int y, const string txt, const color c, const string font, const int pt,
         const int maxW, const int lh, const int maxLines = 3)
  {
   string words[];
   int nw = StringSplit(txt, ' ', words);
   string line = "";
   int k = 0;
   for(int i = 0; i < nw; i++)
     {
      string t = (line == "") ? words[i] : line + " " + words[i];
      if(TW(t, font, pt) > maxW && line != "" && k < maxLines - 1)
        {
         Text(id + IntegerToString(k), x, y + k * lh, line, c, font, pt);
         k++;
         line = words[i];
        }
      else
         line = t;
     }
   if(line != "")
     {
      Text(id + IntegerToString(k), x, y + k * lh, Fit(line, font, pt, maxW), c, font, pt);
      k++;
     }
   return k * lh;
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
   if(g_dirty)
      ChartRedraw();
   g_dirty = false;
  }

color RatioCol(const int t, const int a)
  {
   if(a <= 0)
      return C_T4;
   double r = (double)t / a;
   return (r >= 0.7) ? C_BULL : (r >= 0.5 ? C_WARN : C_BEAR);
  }
color PctCol(const double v) { return (v >= 70) ? C_BULL : (v >= 50 ? C_WARN : C_BEAR); }

int SectionTitle(const string id, const int y, const string t, const string sub = "")
  {
   Rect(id + "_ln", 0, y, PW, 1, C_LINE, C_LINE);
   Text(id, XL, y + 8, t, C_T2, FONT_BOLD, 8);
   if(sub != "")
      Text(id + "_s", XR, y + 9, sub, C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
   return y + 26;
  }

void SetBgH(const int h)
  {
   int i;
   if(g_objMap.TryGetValue(PFX + "bg", i))
      SI(i, 3, OBJPROP_YSIZE, S(h));
  }

void DeleteAll()
  {
   ObjectsDeleteAll(0, PFX);
   g_objMap.Clear();
   g_objN = 0;
   ArrayResize(g_objName, 0);
   ArrayResize(g_objRX, 0);
   ArrayResize(g_objRY, 0);
   ArrayResize(g_objUsed, 0);
   ArrayResize(g_objHidden, 0);
   ArrayResize(g_oI, 0);
   ArrayResize(g_oS, 0);
  }


//==================================================================
//  DÉPLACEMENT DU PANNEAU (glisser l'en-tête)
//==================================================================
string PosGV(const string k) { return "FAF_pos_" + k + "_" + IntegerToString((long)ChartID()); }

void LoadPos()
  {
   g_px = InpPanelX;
   g_py = InpPanelY;
   if(GlobalVariableCheck(PosGV("x")) && GlobalVariableCheck(PosGV("y")))
     {
      g_px = (int)GlobalVariableGet(PosGV("x"));
      g_py = (int)GlobalVariableGet(PosGV("y"));
     }
  }

void SavePos()
  {
   GlobalVariableSet(PosGV("x"), g_px);
   GlobalVariableSet(PosGV("y"), g_py);
  }

void ClampPos()
  {
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS), ch = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);
   if(cw > 0)
      g_px = MathMax(0, MathMin(g_px, cw - S(120)));
   if(ch > 0)
      g_py = MathMax(0, MathMin(g_py, ch - S(30)));
  }

void MoveAll()
  {
   for(int i = 0; i < g_objN; i++)
     {
      SI(i, 0, OBJPROP_XDISTANCE, g_px + g_objRX[i]);
      SI(i, 1, OBJPROP_YDISTANCE, g_py + g_objRY[i]);
     }
   if(g_dirty)
      ChartRedraw();
   g_dirty = false;
  }

void OnMouse(const int mx, const int my, const uint flags)
  {
   bool left = (flags & 1) == 1;
   if(left && !g_prevLeft)
     {
      // on attrape l'en-tête, sauf la zone des deux boutons
      if(mx >= g_px && mx < g_px + S(PW - 230) && my >= g_py && my < g_py + S(46))
        {
         g_drag = true;
         g_dX = mx - g_px;
         g_dY = my - g_py;
         ChartSetInteger(0, CHART_MOUSE_SCROLL, false);
        }
     }
   if(g_drag && left)
     {
      g_px = mx - g_dX;
      g_py = my - g_dY;
      ClampPos();
      MoveAll();
     }
   if(g_drag && !left)
     {
      g_drag = false;
      ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
      SavePos();
     }
   g_prevLeft = left;
  }

//==================================================================
//  ALERTES : une carte sur le graphique (différente de la fenêtre de Pivots)
//==================================================================
void TObj(const string n, const ENUM_OBJECT type)
  {
   if(ObjectFind(0, n) < 0)
      ObjectCreate(0, n, type, 0, 0, 0);
   ObjectSetInteger(0, n, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, n, OBJPROP_BACK, false);
  }

void TLabel(const string n, const int x, const int y, const string t, const color c, const string font, const int pt)
  {
   TObj(n, OBJ_LABEL);
   ObjectSetInteger(0, n, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, n, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, n, OBJPROP_TEXT, t == "" ? " " : t);
   ObjectSetString(0, n, OBJPROP_FONT, font);
   ObjectSetInteger(0, n, OBJPROP_FONTSIZE, F(pt));
   ObjectSetInteger(0, n, OBJPROP_COLOR, c);
  }

void ShowToast(const string head, const string title, const string line, const color col, const color bg, const color bd)
  {
   ObjectsDeleteAll(0, TPFX);
   int cw = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int w = S(420), x = MathMax(4, (cw - w) / 2), y = S(36);
   // ligne coupée en deux morceaux au plus
   string l1 = line, l2 = "";
   if(TW(line, FONT_TXT, 8) > 390)
     {
      string words[];
      int nw = StringSplit(line, ' ', words);
      l1 = "";
      int i = 0;
      for(; i < nw; i++)
        {
         string t = (l1 == "") ? words[i] : l1 + " " + words[i];
         if(TW(t, FONT_TXT, 8) > 390)
            break;
         l1 = t;
        }
      for(; i < nw; i++)
         l2 += (l2 == "" ? "" : " ") + words[i];
     }
   int h = S(l2 == "" ? 78 : 94);
   TObj(TPFX + "bg", OBJ_RECTANGLE_LABEL);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_XSIZE, w);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_YSIZE, h);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TPFX + "bg", OBJPROP_COLOR, bd);
   TObj(TPFX + "bar", OBJ_RECTANGLE_LABEL);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_XSIZE, S(5));
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_YSIZE, h);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_BGCOLOR, col);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TPFX + "bar", OBJPROP_COLOR, col);
   TLabel(TPFX + "h", x + S(16), y + S(8), head, C_T2, FONT_BOLD, 7);
   TLabel(TPFX + "t", x + S(16), y + S(22), title, col, FONT_BOLD, 12);
   TLabel(TPFX + "l1", x + S(16), y + S(46), l1, C_T1, FONT_TXT, 8);
   if(l2 != "")
      TLabel(TPFX + "l2", x + S(16), y + S(62), l2, C_T1, FONT_TXT, 8);
   TObj(TPFX + "ok", OBJ_BUTTON);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_XDISTANCE, x + w - S(44));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_YDISTANCE, y + S(8));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_XSIZE, S(36));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_YSIZE, S(20));
   ObjectSetString(0, TPFX + "ok", OBJPROP_TEXT, "OK");
   ObjectSetString(0, TPFX + "ok", OBJPROP_FONT, FONT_BOLD);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_FONTSIZE, F(8));
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_BGCOLOR, C_CTL);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_COLOR, C_T1);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_BORDER_COLOR, C_LINE);
   ObjectSetInteger(0, TPFX + "ok", OBJPROP_STATE, false);
   g_toastT = TimeLocal();
   ChartRedraw();
  }

void CloseToast()
  {
   ObjectsDeleteAll(0, TPFX);
   g_toastT = 0;
   ChartRedraw();
  }


int  DrawMain(int y);
int  DrawDetail(int y);
int  DrawAgenda(int y, const int onlyCcy, const int maxRows);
void AlertRelease(const int e, const double a, const double f, const double z);

//==================================================================
//  CALENDRIER : surprises normalisées, impact appris, thèmes, banques centrales
//==================================================================
#define EV_MAX   400
#define REL_MAX  3000
#define TH_INF   0
#define TH_EMP   1
#define TH_CRO   2
#define TH_CON   3
string THN[4] = {"Inflation","Emploi","Croissance","Consommation"};

struct EvStat
  {
   ulong    id;
   int      ccy;
   string   name;
   string   code;
   int      sector;
   int      imp;
   int      digits;
   int      unit;
   int      mult;
   double   sd;          // écart habituel des surprises (réel − prévu)
   double   beta;        // réaction de la devise (%) pour une surprise de 1 écart, dans le bon sens
   int      nReact;      // publications utilisées pour mesurer la réaction
   int      sign;        // +1 un chiffre plus haut soutient la devise, −1 il la pénalise
   bool     isRate;      // décision de taux d'une banque centrale
  };
EvStat   g_ev[];
int      g_evN = 0;

struct Rel                // une publication récente (pour les scores)
  {
   int      ev;
   datetime t;
   double   act, fc, prv;
   double   z;            // surprise normalisée, dans le sens de la devise
  };
Rel      g_rel[];
int      g_relN = 0;

// par devise
double   g_score[8], g_theme[8][4], g_surp[8], g_clim[8];
int      g_rankF[8];          // rang fondamental (0 = le meilleur)
double   g_rate[8], g_rateChg[8];
datetime g_rateT[8], g_rateNext[8];
int      g_ratePause[8];
bool     g_rateOk[8];
datetime g_nextHigh[8], g_lastHigh[8];
int      g_loadStage = 0;     // 0..7 : devises en cours de chargement ; 8 : prêt
ulong    g_chg = 0;
datetime g_lastFull = 0;

// duel (prix en direct)
double   g_pct[28];
int      g_wins[8];
double   g_avg[8];
int      g_order[8];
int      g_rankOf[8];
bool     g_duelReady = false;

// agenda
struct Ag
  {
   int      ev;
   datetime t;
   double   fc, prv;
  };
Ag       g_ag[];
int      g_agN = 0;

// dernière annonce publiée
int      g_liveEv = -1;
datetime g_liveT = 0;
double   g_liveA = 0, g_liveF = 0, g_liveP = 0, g_liveZ = 0;
ulong    g_alerted[];
int      g_alertedN = 0;

//------------------------------------------------------------------
double CalVal(const long v) { return (v == LONG_MIN) ? EMPTY_VALUE : v / 1000000.0; }

string Lower(string s)
  {
   StringToLower(s);
   return s;
  }

int SectorTheme(const int sector)
  {
   if(sector == CALENDAR_SECTOR_PRICES)
      return TH_INF;
   if(sector == CALENDAR_SECTOR_JOBS)
      return TH_EMP;
   if(sector == CALENDAR_SECTOR_GDP || sector == CALENDAR_SECTOR_BUSINESS || sector == CALENDAR_SECTOR_TRADE)
      return TH_CRO;
   if(sector == CALENDAR_SECTOR_CONSUMER || sector == CALENDAR_SECTOR_HOUSING)
      return TH_CON;
   return -1;
  }

double HalfLife(const int sector)
  {
   if(sector == CALENDAR_SECTOR_PRICES)
      return 30;
   if(sector == CALENDAR_SECTOR_JOBS)
      return 21;
   if(sector == CALENDAR_SECTOR_GDP)
      return 45;
   if(sector == CALENDAR_SECTOR_MONEY)
      return 30;
   return 14;
  }

string FmtVal(const int e, const double v)
  {
   if(v == EMPTY_VALUE)
      return "—";
   string suf = "";
   int m = g_ev[e].mult;
   if(m == CALENDAR_MULTIPLIER_THOUSANDS)
      suf = " k";
   else if(m == CALENDAR_MULTIPLIER_MILLIONS)
      suf = " M";
   else if(m == CALENDAR_MULTIPLIER_BILLIONS)
      suf = " Md";
   else if(m == CALENDAR_MULTIPLIER_TRILLIONS)
      suf = " T";
   if(g_ev[e].unit == CALENDAR_UNIT_PERCENT)
      suf += " %";
   return Num(v, MathMax(0, MathMin(3, g_ev[e].digits))) + suf;
  }

// mouvement (%) de la devise c entre t0 et t1, moyenne de ses 7 paires (bougies M15)
double CcyMove(const int c, const datetime t0, const datetime t1, const ENUM_TIMEFRAMES tf)
  {
   double sum = 0;
   int n = 0;
   for(int o = 0; o < 8; o++)
     {
      if(o == c)
         continue;
      int p = g_pi[c][o];
      if(!g_p[p].exists)
         continue;
      string s = g_p[p].sym;
      int s0 = iBarShift(s, tf, t0 - 1, false), s1 = iBarShift(s, tf, t1 - 1, false);
      if(s0 < 0 || s1 < 0 || s1 > s0)
         continue;
      double c0 = iClose(s, tf, s0), c1 = iClose(s, tf, s1);
      if(c0 <= 0 || c1 <= 0)
         continue;
      double r = (c1 / c0 - 1.0) * 100.0;
      sum += (g_p[p].b == c) ? r : -r;
      n++;
     }
   return (n >= 4) ? sum / n : EMPTY_VALUE;
  }

// charge et étudie tous les indicateurs d'une devise (historique, écart habituel, sens, impact appris)
void LoadCurrency(const int c)
  {
   MqlCalendarEvent evs[];
   int ne = CalendarEventByCurrency(CCY[c], evs);
   datetime now = TimeTradeServer();
   for(int k = 0; k < ne && g_evN < EV_MAX; k++)
     {
      if(evs[k].type != CALENDAR_TYPE_INDICATOR)
         continue;
      string code = Lower(evs[k].event_code), nm = Lower(evs[k].name);
      bool isRate = (evs[k].sector == CALENDAR_SECTOR_MONEY && (StringFind(code, "interest-rate-decision") >= 0 || StringFind(code, "rate-decision") >= 0
                     || (StringFind(code, "rate") >= 0 && StringFind(code, "decision") >= 0)));
      if(evs[k].importance < InpMinImp && !isRate)
         continue;
      MqlCalendarValue vals[];
      int nv = CalendarValueHistoryByEvent(evs[k].id, vals, now - InpHistDays * 86400, now + 160 * 86400);
      if(nv <= 0)
         continue;
      int e = g_evN++;
      ArrayResize(g_ev, g_evN, 64);
      g_ev[e].id = evs[k].id;
      g_ev[e].ccy = c;
      g_ev[e].name = evs[k].name;
      g_ev[e].code = evs[k].event_code;
      g_ev[e].sector = (int)evs[k].sector;
      g_ev[e].imp = (int)evs[k].importance;
      g_ev[e].digits = (int)evs[k].digits;
      g_ev[e].unit = (int)evs[k].unit;
      g_ev[e].mult = (int)evs[k].multiplier;
      g_ev[e].isRate = isRate;
      // écart habituel des surprises et sens (vote avec le champ « impact » de MetaQuotes)
      double s2 = 0;
      int ns = 0, vote = 0;
      for(int i = 0; i < nv; i++)
        {
         double a = CalVal(vals[i].actual_value), f = CalVal(vals[i].forecast_value);
         if(a == EMPTY_VALUE || f == EMPTY_VALUE)
            continue;
         double s = a - f;
         s2 += s * s;
         ns++;
         if(s != 0 && vals[i].impact_type == CALENDAR_IMPACT_POSITIVE)
            vote += (s > 0) ? 1 : -1;
         if(s != 0 && vals[i].impact_type == CALENDAR_IMPACT_NEGATIVE)
            vote += (s > 0) ? -1 : 1;
        }
      g_ev[e].sd = (ns >= 6) ? MathSqrt(s2 / ns) : 0;
      if(vote != 0)
         g_ev[e].sign = (vote > 0) ? 1 : -1;
      else
         g_ev[e].sign = (StringFind(code, "unemployment") >= 0 || StringFind(code, "jobless") >= 0 || StringFind(code, "claims") >= 0) ? -1 : 1;
      // impact appris : réaction de la devise à une surprise de 1 écart
      double sxy = 0, sxx = 0;
      int nr = 0;
      for(int i = 0; i < nv && g_ev[e].sd > 0; i++)
        {
         if(vals[i].time > now - InpReactMin * 60)
            continue;
         double a = CalVal(vals[i].actual_value), f = CalVal(vals[i].forecast_value);
         if(a == EMPTY_VALUE || f == EMPTY_VALUE)
            continue;
         double z = g_ev[e].sign * (a - f) / g_ev[e].sd;
         if(MathAbs(z) < 0.2)
            continue;
         double r = CcyMove(c, vals[i].time, vals[i].time + InpReactMin * 60, PERIOD_M15);
         if(r == EMPTY_VALUE)
            continue;
         sxy += r * z;
         sxx += z * z;
         nr++;
        }
      g_ev[e].nReact = nr;
      g_ev[e].beta = (nr >= 8 && sxx > 0) ? sxy / sxx : 0;
      // publications récentes (scores) et banque centrale
      for(int i = 0; i < nv; i++)
        {
         double a = CalVal(vals[i].actual_value);
         if(a == EMPTY_VALUE || vals[i].time > now || vals[i].time < now - InpScoreDays * 86400)
            continue;
         double f = CalVal(vals[i].forecast_value), pv = CalVal(vals[i].revised_prev_value);
         if(pv == EMPTY_VALUE)
            pv = CalVal(vals[i].prev_value);
         if(g_relN >= REL_MAX)
            break;
         ArrayResize(g_rel, g_relN + 1, 256);
         g_rel[g_relN].ev = e;
         g_rel[g_relN].t = vals[i].time;
         g_rel[g_relN].act = a;
         g_rel[g_relN].fc = f;
         g_rel[g_relN].prv = pv;
         g_rel[g_relN].z = (f != EMPTY_VALUE && g_ev[e].sd > 0) ? MathMax(-3.0, MathMin(3.0, g_ev[e].sign * (a - f) / g_ev[e].sd)) : 0;
         g_relN++;
        }
      if(isRate && !g_rateOk[c])
        {
         double last = EMPTY_VALUE, before = EMPTY_VALUE;
         datetime lt = 0;
         int pause = 0;
         datetime nx = 0;
         for(int i = 0; i < nv; i++)
           {
            double a = CalVal(vals[i].actual_value);
            if(vals[i].time > now)
              {
               if(nx == 0 || vals[i].time < nx)
                  nx = vals[i].time;
               continue;
              }
            if(a == EMPTY_VALUE)
               continue;
            if(vals[i].time > lt)
              {
               before = last;
               last = a;
               lt = vals[i].time;
              }
           }
         if(last != EMPTY_VALUE)
           {
            g_rateOk[c] = true;
            g_rate[c] = last;
            g_rateT[c] = lt;
            g_rateNext[c] = nx;
            // dernier changement de taux et nombre de réunions en pause
            double chg = 0;
            datetime tt[];
            double aa[];
            int m = 0;
            for(int i = 0; i < nv; i++)
              {
               double a = CalVal(vals[i].actual_value);
               if(a == EMPTY_VALUE || vals[i].time > now)
                  continue;
               ArrayResize(tt, m + 1);
               ArrayResize(aa, m + 1);
               tt[m] = vals[i].time;
               aa[m] = a;
               m++;
              }
            // tri par date
            for(int i = 0; i < m - 1; i++)
               for(int j = 0; j < m - 1 - i; j++)
                  if(tt[j] > tt[j + 1])
                    {
                     datetime t0 = tt[j]; tt[j] = tt[j + 1]; tt[j + 1] = t0;
                     double a0 = aa[j]; aa[j] = aa[j + 1]; aa[j + 1] = a0;
                    }
            for(int i = m - 1; i > 0; i--)
              {
               if(MathAbs(aa[i] - aa[i - 1]) > 1e-9)
                 {
                  chg = aa[i] - aa[i - 1];
                  break;
                 }
               pause++;
              }
            g_rateChg[c] = chg;
            g_ratePause[c] = pause;
           }
        }
     }
  }

// scores des 8 devises à partir des publications récentes
void ComputeScores()
  {
   datetime now = TimeTradeServer();
   for(int c = 0; c < 8; c++)
     {
      g_score[c] = 0;
      g_surp[c] = 0;
      for(int t = 0; t < 4; t++)
         g_theme[c][t] = 0;
     }
   double wz[8], ww[8];
   ArrayInitialize(wz, 0);
   ArrayInitialize(ww, 0);
   for(int i = 0; i < g_relN; i++)
     {
      int e = g_rel[i].ev, c = g_ev[e].ccy;
      if(g_rel[i].fc == EMPTY_VALUE || g_ev[e].sd <= 0)
         continue;
      double w = (g_ev[e].nReact >= 8) ? MathMax(g_ev[e].beta, 0.01) : (g_ev[e].imp >= CALENDAR_IMPORTANCE_HIGH ? 0.10 : 0.04);
      double age = (double)(now - g_rel[i].t) / 86400.0;
      double dec = MathPow(0.5, age / HalfLife(g_ev[e].sector));
      double x = w * g_rel[i].z * dec;
      g_score[c] += x;
      int th = SectorTheme(g_ev[e].sector);
      if(th >= 0)
         g_theme[c][th] += x;
      if(age <= 30)
        {
         wz[c] += w * g_rel[i].z;
         ww[c] += w;
        }
     }
   for(int c = 0; c < 8; c++)
     {
      // orientation de la banque centrale : le dernier changement de taux pèse, en s'effaçant sur ~4 mois
      if(g_rateOk[c] && g_rateChg[c] != 0)
        {
         double age = (double)(now - g_rateT[c]) / 86400.0;
         g_score[c] += 0.15 * (g_rateChg[c] > 0 ? 1 : -1) * MathPow(0.5, age / 60.0);
        }
      g_score[c] = 100.0 * MathTanh(g_score[c] / InpScoreScale);
      for(int t = 0; t < 4; t++)
         g_theme[c][t] = 100.0 * MathTanh(g_theme[c][t] / InpScoreScale);
      g_surp[c] = (ww[c] > 0) ? wz[c] / ww[c] : 0;
     }
   int ord[8];
   for(int c = 0; c < 8; c++)
      ord[c] = c;
   for(int i = 0; i < 7; i++)
      for(int j = 0; j < 7 - i; j++)
         if(g_score[ord[j + 1]] > g_score[ord[j]])
           {
            int t0 = ord[j]; ord[j] = ord[j + 1]; ord[j + 1] = t0;
           }
   for(int r = 0; r < 8; r++)
      g_rankF[ord[r]] = r;
  }

// agenda des prochaines heures et annonces fortes à venir / passées
void BuildAgenda()
  {
   g_agN = 0;
   datetime now = TimeTradeServer();
   for(int c = 0; c < 8; c++)
     {
      g_nextHigh[c] = 0;
      g_lastHigh[c] = 0;
     }
   MqlCalendarValue vals[];
   for(int c = 0; c < 8; c++)
     {
      int nv = CalendarValueHistory(vals, now - 6 * 3600, now + InpAgendaHours * 3600, NULL, CCY[c]);
      for(int i = 0; i < nv; i++)
        {
         int e = -1;
         for(int q = 0; q < g_evN; q++)
            if(g_ev[q].id == vals[i].event_id)
              {
               e = q;
               break;
              }
         if(e < 0)
            continue;
         bool high = (g_ev[e].imp >= CALENDAR_IMPORTANCE_HIGH || g_ev[e].isRate);
         if(vals[i].time > now)
           {
            if(high && (g_nextHigh[c] == 0 || vals[i].time < g_nextHigh[c]))
               g_nextHigh[c] = vals[i].time;
            ArrayResize(g_ag, g_agN + 1, 32);
            g_ag[g_agN].ev = e;
            g_ag[g_agN].t = vals[i].time;
            g_ag[g_agN].fc = CalVal(vals[i].forecast_value);
            double pv = CalVal(vals[i].revised_prev_value);
            g_ag[g_agN].prv = (pv != EMPTY_VALUE) ? pv : CalVal(vals[i].prev_value);
            g_agN++;
           }
         else if(high && vals[i].time > g_lastHigh[c])
            g_lastHigh[c] = vals[i].time;
        }
     }
   for(int i = 0; i < g_agN - 1; i++)
      for(int j = 0; j < g_agN - 1 - i; j++)
         if(g_ag[j].t > g_ag[j + 1].t)
           {
            Ag t0 = g_ag[j];
            g_ag[j] = g_ag[j + 1];
            g_ag[j + 1] = t0;
           }
   // pour l'Analyste
   for(int c = 0; c < 8; c++)
     {
      GlobalVariableSet("FAF_next_" + CCY[c], (double)g_nextHigh[c]);
      GlobalVariableSet("FAF_last_" + CCY[c], (double)g_lastHigh[c]);
      GlobalVariableSet("FAF_score_" + CCY[c], g_score[c]);
      GlobalVariableSet("FAF_clim_" + CCY[c], g_clim[c]);
     }
  }

// nouvelle publication (CalendarValueLast) : on l'ajoute, on recalcule, on alerte
bool CheckReleases()
  {
   MqlCalendarValue vals[];
   int nv = CalendarValueLast(g_chg, vals);
   bool any = false;
   datetime now = TimeTradeServer();
   for(int i = 0; i < nv; i++)
     {
      double a = CalVal(vals[i].actual_value);
      if(a == EMPTY_VALUE || vals[i].time < now - 3 * 3600)
         continue;
      int e = -1;
      for(int q = 0; q < g_evN; q++)
         if(g_ev[q].id == vals[i].event_id)
           {
            e = q;
            break;
           }
      if(e < 0)
         continue;
      bool known = false;
      for(int r = 0; r < g_relN; r++)
         if(g_rel[r].ev == e && g_rel[r].t == vals[i].time)
            known = true;
      double f = CalVal(vals[i].forecast_value), pv = CalVal(vals[i].revised_prev_value);
      if(pv == EMPTY_VALUE)
         pv = CalVal(vals[i].prev_value);
      double z = (f != EMPTY_VALUE && g_ev[e].sd > 0) ? MathMax(-3.0, MathMin(3.0, g_ev[e].sign * (a - f) / g_ev[e].sd)) : 0;
      if(!known && g_relN < REL_MAX)
        {
         ArrayResize(g_rel, g_relN + 1, 256);
         g_rel[g_relN].ev = e;
         g_rel[g_relN].t = vals[i].time;
         g_rel[g_relN].act = a;
         g_rel[g_relN].fc = f;
         g_rel[g_relN].prv = pv;
         g_rel[g_relN].z = z;
         g_relN++;
        }
      if(vals[i].time >= g_liveT)
        {
         g_liveEv = e;
         g_liveT = vals[i].time;
         g_liveA = a;
         g_liveF = f;
         g_liveP = pv;
         g_liveZ = z;
        }
      any = true;
      if(InpAlertOn && InpAlertRelease && !known && g_ev[e].imp >= CALENDAR_IMPORTANCE_HIGH)
         AlertRelease(e, a, f, z);
     }
   return any;
  }

// interprétation d'une publication (règles économiques classiques)
string Interpret(const int e, const double z)
  {
   string cc = CCY[g_ev[e].ccy];
   string th;
   int s = g_ev[e].sector;
   bool good = (z > 0.5), bad = (z < -0.5);
   if(!good && !bad)
      return "Conforme aux prévisions : peu d'effet attendu sur le " + cc + ".";
   if(s == CALENDAR_SECTOR_PRICES)
      th = good ? "Inflation plus forte que prévu : banque centrale plus ferme" : "Inflation plus faible que prévu : banque centrale plus souple";
   else if(s == CALENDAR_SECTOR_JOBS)
      th = good ? "Emploi meilleur que prévu : économie solide" : "Emploi moins bon que prévu : économie fragile";
   else if(s == CALENDAR_SECTOR_GDP || s == CALENDAR_SECTOR_BUSINESS)
      th = good ? "Activité meilleure que prévu : croissance plus forte" : "Activité moins bonne que prévu : croissance plus faible";
   else if(s == CALENDAR_SECTOR_CONSUMER || s == CALENDAR_SECTOR_HOUSING)
      th = good ? "Demande meilleure que prévu : consommation solide" : "Demande moins bonne que prévu : consommation faible";
   else if(s == CALENDAR_SECTOR_MONEY)
      th = good ? "Politique monétaire plus ferme que prévu" : "Politique monétaire plus souple que prévu";
   else
      th = good ? "Chiffre meilleur que prévu" : "Chiffre moins bon que prévu";
   return th + ", donc " + cc + (good ? " soutenu." : " pénalisé.");
  }

string Scenario(const int e, const double fc)
  {
   if(fc == EMPTY_VALUE || g_ev[e].sd <= 0)
      return "Pas de prévision : réaction difficile à anticiper.";
   string cc = CCY[g_ev[e].ccy];
   double thr = fc + g_ev[e].sign * g_ev[e].sd;
   string mv = (g_ev[e].nReact >= 8) ? " (≈ " + SNum(g_ev[e].beta, 2) + " % sur le " + cc + ")" : "";
   return string(g_ev[e].sign > 0 ? "Au-dessus de " : "En dessous de ") + FmtVal(e, thr) + " : " + cc + " ↑" + mv;
  }

//==================================================================
//  CLIMAT DE MARCHÉ (symboles du courtier, sans internet)
//==================================================================
#define CL_IDX 0
#define CL_DXY 1
#define CL_GOLD 2
#define CL_OIL 3
#define CL_COP 4
#define CL_EM 5
#define CL_CNH 6
#define CL_VIX 7
#define CL_XAUC 8
string   g_clSym[];
int      g_clType[];
string   g_clLab[];
int      g_clCcy[];          // pour l'or dans une devise
double   g_clChg[], g_clZ[];
int      g_clN = 0;
double   g_risk = 0;
string   g_riskTxt = "", g_climLine = "", g_climImp = "", g_goldLine = "";

void ClAdd(const string sym, const int type, const string lab, const int ccy)
  {
   for(int i = 0; i < g_clN; i++)
      if(g_clType[i] == type && g_clLab[i] == lab)
         return;
   ArrayResize(g_clSym, g_clN + 1);
   ArrayResize(g_clType, g_clN + 1);
   ArrayResize(g_clLab, g_clN + 1);
   ArrayResize(g_clCcy, g_clN + 1);
   ArrayResize(g_clChg, g_clN + 1);
   ArrayResize(g_clZ, g_clN + 1);
   g_clSym[g_clN] = sym;
   g_clType[g_clN] = type;
   g_clLab[g_clN] = lab;
   g_clCcy[g_clN] = ccy;
   g_clChg[g_clN] = 0;
   g_clZ[g_clN] = 0;
   g_clN++;
   SymbolSelect(sym, true);
  }

void DetectClimate()
  {
   g_clN = 0;
   string idx[] = {"US500","US100","US30","US2000","EU50","UK100","AUS200","SPN35","GER40","DE40","JP225","JPN225","FRA40","HK50","SPX500","NAS100"};
   int tot = SymbolsTotal(false);
   for(int i = 0; i < tot; i++)
     {
      string s = SymbolName(i, false), k = s;
      StringToUpper(k);
      int dot = StringFind(k, ".");
      if(dot > 0)
         k = StringSubstr(k, 0, dot);
      for(int q = 0; q < ArraySize(idx); q++)
         if(k == idx[q])
            ClAdd(s, CL_IDX, idx[q], -1);
      if(k == "DXY" || k == "USDX" || k == "USDINDEX")
         ClAdd(s, CL_DXY, "DXY", 4);
      if(k == "XAUUSD")
         ClAdd(s, CL_GOLD, "Or", -1);
      if(k == "USOIL" || k == "WTI" || k == "XTIUSD")
         ClAdd(s, CL_OIL, "Pétrole", 5);
      if(k == "UKOIL" || k == "BRENT" || k == "XBRUSD")
         ClAdd(s, CL_OIL, "Brent", 5);
      if(k == "XCUUSD" || k == "COPPER")
         ClAdd(s, CL_COP, "Cuivre", 2);
      if(k == "USDMXN" || k == "USDZAR")
         ClAdd(s, CL_EM, k, -1);
      if(k == "USDCNH")
         ClAdd(s, CL_CNH, "USDCNH", -1);
      if(k == "VIX")
         ClAdd(s, CL_VIX, "VIX", -1);
      for(int c = 0; c < 8; c++)
         if(k == "XAU" + CCY[c])
            ClAdd(s, CL_XAUC, "XAU" + CCY[c], c);
     }
  }

void ComputeClimate()
  {
   double sIdx = 0, sEm = 0, zDxy = 0, zGold = 0, zOil = 0, zCop = 0, zCnh = 0, zVix = 0;
   int nIdx = 0, nEm = 0, nOil = 0;
   bool hDxy = false, hGold = false, hCop = false, hCnh = false, hVix = false;
   for(int i = 0; i < g_clN; i++)
     {
      string s = g_clSym[i];
      MqlTick t;
      double op = iOpen(s, PERIOD_D1, 0);
      if(!SymbolInfoTick(s, t) || t.bid <= 0 || op <= 0)
         continue;
      g_clChg[i] = (t.bid / op - 1.0) * 100.0;
      double adr = 0;
      int n = 0;
      for(int d = 1; d <= 15; d++)
        {
         double h = iHigh(s, PERIOD_D1, d), l = iLow(s, PERIOD_D1, d), c = iClose(s, PERIOD_D1, d);
         if(c > 0 && h > l)
           {
            adr += (h - l) / c * 100.0;
            n++;
           }
        }
      adr = (n > 0) ? adr / n : 1;
      g_clZ[i] = g_clChg[i] / MathMax(adr, 1e-6);
      switch(g_clType[i])
        {
         case CL_IDX: sIdx += g_clZ[i]; nIdx++; break;
         case CL_EM:  sEm += g_clZ[i]; nEm++; break;
         case CL_DXY: zDxy = g_clZ[i]; hDxy = true; break;
         case CL_GOLD: zGold = g_clZ[i]; hGold = true; break;
         case CL_OIL: zOil += g_clZ[i]; nOil++; break;
         case CL_COP: zCop = g_clZ[i]; hCop = true; break;
         case CL_CNH: zCnh = g_clZ[i]; hCnh = true; break;
         case CL_VIX: zVix = g_clZ[i]; hVix = true; break;
        }
     }
   if(nOil > 0)
      zOil /= nOil;
   double idxM = (nIdx > 0) ? sIdx / nIdx : 0, emM = (nEm > 0) ? sEm / nEm : 0;
   g_risk = idxM - 0.5 * emM - (hVix ? 0.3 * zVix : 0);
   g_riskTxt = (g_risk > 0.4) ? "Appétit pour le risque" : (g_risk < -0.4 ? "Aversion au risque" : "Climat neutre");
   double raw[8];
   raw[0] = 0.2 * g_risk - 0.3 * zDxy;                       // EUR
   raw[1] = 0.2 * g_risk - 0.2 * zDxy;                       // GBP
   raw[2] = 0.6 * g_risk + 0.4 * zCop - 0.3 * zCnh + 0.2 * zGold;   // AUD
   raw[3] = 0.6 * g_risk + 0.2 * zCop - 0.3 * zCnh;          // NZD
   raw[4] = -0.3 * g_risk + 0.6 * zDxy;                      // USD
   raw[5] = 0.3 * g_risk + 0.6 * zOil;                       // CAD
   raw[6] = -0.5 * g_risk + 0.2 * zGold;                     // CHF
   raw[7] = -0.7 * g_risk;                                   // JPY
   for(int c = 0; c < 8; c++)
      g_clim[c] = 100.0 * MathTanh(raw[c]);
   // lignes de lecture
   g_climLine = "";
   for(int i = 0; i < g_clN; i++)
     {
      if(g_clType[i] == CL_XAUC)
         continue;
      if(StringLen(g_climLine) > 160)
         break;
      g_climLine += (g_climLine == "" ? "" : " · ") + g_clLab[i] + " " + SNum(g_clChg[i], 2) + " %";
     }
   if(g_climLine == "")
      g_climLine = "Aucun indice, métal ou pétrole trouvé chez ce courtier.";
   int ord[8];
   for(int c = 0; c < 8; c++)
      ord[c] = c;
   for(int i = 0; i < 7; i++)
      for(int j = 0; j < 7 - i; j++)
         if(g_clim[ord[j + 1]] > g_clim[ord[j]])
           {
            int t0 = ord[j]; ord[j] = ord[j + 1]; ord[j + 1] = t0;
           }
   string fav = "", pen = "";
   for(int r = 0; r < 3; r++)
      if(g_clim[ord[r]] > 15)
         fav += (fav == "" ? "" : ", ") + CCY[ord[r]];
   for(int r = 7; r >= 5; r--)
      if(g_clim[ord[r]] < -15)
         pen += (pen == "" ? "" : ", ") + CCY[ord[r]];
   g_climImp = "Favorise : " + (fav == "" ? "—" : fav) + "   ·   Pénalise : " + (pen == "" ? "—" : pen);
   g_goldLine = "";
   for(int i = 0; i < g_clN; i++)
      if(g_clType[i] == CL_XAUC)
         g_goldLine += (g_goldLine == "" ? "Contre l'or : " : " · ") + CCY[g_clCcy[i]] + " " + SNum(-g_clChg[i], 2) + " %";
  }

//==================================================================
//  DUEL (prix en direct, même moteur que l'Analyste)
//==================================================================
void ComputeDuel()
  {
   g_duelReady = false;
   int ok = 0;
   for(int p = 0; p < 28; p++)
     {
      g_pct[p] = 0;
      MqlTick t;
      if(!g_p[p].exists || !SymbolInfoTick(g_p[p].sym, t) || t.bid <= 0)
         continue;
      double ref = iOpen(g_p[p].sym, PERIOD_D1, 0);
      if(ref <= 0)
         continue;
      g_pct[p] = (t.bid / ref - 1.0) * 100.0;
      ok++;
     }
   if(ok < 28)
      return;
   RankFrom(g_pct, g_wins, g_avg, g_order);
   for(int r = 0; r < 8; r++)
      g_rankOf[g_order[r]] = r;
   g_duelReady = true;
  }

//==================================================================
//  ALERTES
//==================================================================
bool Alerted(const ulong key)
  {
   for(int i = 0; i < g_alertedN; i++)
      if(g_alerted[i] == key)
         return true;
   return false;
  }
void MarkAlerted(const ulong key)
  {
   ArrayResize(g_alerted, g_alertedN + 1, 64);
   g_alerted[g_alertedN++] = key;
  }

string HeadNow()
  {
   MqlDateTime b;
   TimeToStruct(ServerToBenin(TimeTradeServer()), b);
   return StringFormat("FOREXAVERAGE · FONDAMENTAL · %02d:%02d", b.hour, b.min);
  }

bool DuelCcy(const int c)
  {
   if(!g_duelReady)
      return true;
   int r = g_rankOf[c];
   return (r <= 1 || r >= 6);
  }

void AlertRelease(const int e, const double a, const double f, const double z)
  {
   int c = g_ev[e].ccy;
   if(InpAlertDuelOnly && !DuelCcy(c))
      return;
   string msg = "Réel " + FmtVal(e, a) + " · prévu " + FmtVal(e, f) + " · surprise " + SNum(z, 1) + " σ. " + Interpret(e, z);
   bool good = (z > 0.5), bad = (z < -0.5);
   ShowToast(HeadNow(), "ANNONCE PUBLIÉE · " + CCY[c] + " · " + g_ev[e].name, msg, good ? C_BULL : (bad ? C_BEAR : C_WARN),
             good ? C_BULL_BG : (bad ? C_BEAR_BG : C_WARN_BG), C_LINE);
   if(InpSound != "")
      PlaySound(InpSound);
   if(InpAlertPush)
      SendNotification(CCY[c] + " " + g_ev[e].name + " : " + msg);
  }

void CheckUpcoming()
  {
   if(!InpAlertOn)
      return;
   datetime now = TimeTradeServer();
   for(int i = 0; i < g_agN; i++)
     {
      int e = g_ag[i].ev, c = g_ev[e].ccy;
      if(!(g_ev[e].imp >= CALENDAR_IMPORTANCE_HIGH || g_ev[e].isRate))
         continue;
      long dt = (long)(g_ag[i].t - now);
      if(dt <= 0 || dt > InpAlertBefore * 60)
         continue;
      if(InpAlertDuelOnly && !DuelCcy(c))
         continue;
      ulong key = g_ev[e].id * 1000003 + (ulong)g_ag[i].t;
      if(Alerted(key))
         continue;
      MarkAlerted(key);
      string msg = "Prévu " + FmtVal(e, g_ag[i].fc) + " · précédent " + FmtVal(e, g_ag[i].prv) + ". " + Scenario(e, g_ag[i].fc);
      ShowToast(HeadNow(), "ANNONCE DANS " + IntegerToString((int)(dt / 60) + 1) + " MIN · " + CCY[c] + " · " + g_ev[e].name, msg, C_WARN, C_WARN_BG, C_LINE);
      if(InpSound != "")
         PlaySound(InpSound);
      if(InpAlertPush)
         SendNotification("Dans " + IntegerToString((int)(dt / 60) + 1) + " min : " + CCY[c] + " " + g_ev[e].name + ". " + msg);
     }
  }

//==================================================================
//  PANNEAU
//==================================================================
bool     g_detail = false, g_collapsed = false;
int      g_sel = 4;               // devise affichée dans le détail (USD par défaut)
string   g_read = "";

string Countdown(const datetime t)
  {
   long d = (long)(t - TimeTradeServer());
   if(d < 0)
      return "passé";
   int h = (int)(d / 3600), m = (int)((d % 3600) / 60);
   return (h > 0) ? StringFormat("dans %d h %02d", h, m) : StringFormat("dans %d min", m);
  }

string BeninHM(const datetime t)
  {
   MqlDateTime b;
   TimeToStruct(ServerToBenin(t), b);
   return StringFormat("%02d:%02d", b.hour, b.min);
  }

string Arrow(const double v) { return (v > 20) ? "↑" : (v < -20 ? "↓" : "="); }
color  ACol(const double v)  { return (v > 20) ? C_BULL : (v < -20 ? C_BEAR : C_T2); }

string RateTxt(const int c)
  {
   if(!g_rateOk[c])
      return "taux inconnu";
   string mv = (g_rateChg[c] > 0) ? "hausse" : (g_rateChg[c] < 0 ? "baisse" : "pause");
   string s = Num(g_rate[c], 2) + " % · " + (g_ratePause[c] > 0 ? "pause ×" + IntegerToString(g_ratePause[c]) : "dernière : " + mv);
   if(g_ratePause[c] > 0 && g_rateChg[c] != 0)
      s += " (après " + mv + ")";
   return s;
  }

string Pressure(const int c)
  {
   double inf = g_theme[c][TH_INF], emp = g_theme[c][TH_EMP];
   if(inf > 20 && emp >= -10)
      return "pression à la hausse des taux";
   if(inf < -20 && emp <= 10)
      return "pression à la baisse des taux";
   return "pas de pression nette";
  }

// accord entre le duel et le fondamental : 1 d'accord, -1 contraire, 0 neutre
int Accord(const int c)
  {
   if(!g_duelReady)
      return 0;
   if(g_wins[c] >= 5)
      return (g_score[c] > 10) ? 1 : (g_score[c] < -10 ? -1 : 0);
   if(g_wins[c] <= 2)
      return (g_score[c] < -10) ? 1 : (g_score[c] > 10 ? -1 : 0);
   return 0;
  }

void BuildReading()
  {
   int top = 0, bot = 0;
   for(int c = 0; c < 8; c++)
     {
      if(g_rankF[c] == 0)
         top = c;
      if(g_rankF[c] == 7)
         bot = c;
     }
   string why = "";
   for(int t = 0; t < 4; t++)
      if(g_theme[top][t] > 20)
         why += (why == "" ? "" : ", ") + Lower(THN[t]);
   g_read = "Le " + CCY[top] + " a le meilleur appui fondamental (" + SNum(g_score[top], 0) + (why != "" ? " : " + why + " au-dessus des prévisions" : "") + "). "
            + "En bas, le " + CCY[bot] + " (" + SNum(g_score[bot], 0) + "). ";
   if(g_clN > 0)
      g_read += g_riskTxt + ". ";
   if(g_duelReady)
     {
      int s = g_order[0], w = g_order[7];
      int ac = 0;
      if(g_score[s] > g_score[w] + 20)
         ac = 1;
      else if(g_score[s] < g_score[w] - 20)
         ac = -1;
      g_read += "Duel : " + CCY[s] + " " + IntegerToString(g_wins[s]) + "/7 contre " + CCY[w] + " " + IntegerToString(g_wins[w]) + "/7, "
                + (ac > 0 ? "la force du jour a un appui fondamental." : (ac < 0 ? "attention, le fondamental va contre la force du jour." : "le fondamental ne tranche pas."));
     }
  }

void DrawBar(const string id, const int x, const int y, const int w, const double v)
  {
   Rect(id + "_b", x, y, w, 6, C_CTL, C_CTL);
   int half = w / 2, len = (int)MathRound(MathMin(MathAbs(v), 100.0) / 100.0 * half);
   if(len < 1)
      len = 1;
   Rect(id + "_f", v >= 0 ? x + half : x + half - len, y, len, 6, v >= 0 ? C_BULL : C_BEAR, v >= 0 ? C_BULL : C_BEAR);
   Rect(id + "_m", x + half, y - 2, 1, 10, C_T4, C_T4);
  }

int DrawLive(int y)
  {
   if(g_liveEv < 0 || TimeTradeServer() - g_liveT > 90 * 60)
      return y;
   int e = g_liveEv, c = g_ev[e].ccy;
   bool good = (g_liveZ > 0.5), bad = (g_liveZ < -0.5);
   color col = good ? C_BULL : (bad ? C_BEAR : C_WARN);
   Rect("lv_bg", 0, y, PW, 96, good ? C_BULL_BG : (bad ? C_BEAR_BG : C_WARN_BG), C_LINE);
   Rect("lv_bar", 0, y, 4, 96, col, col);
   Text("lv_h", XL + 4, y + 8, "ANNONCE PUBLIÉE · " + BeninHM(g_liveT) + " · " + CCY[c], C_T2, FONT_BOLD, 7);
   Text("lv_t", XL + 4, y + 22, Fit(g_ev[e].name, FONT_BOLD, 11, PW - 2 * XL), C_T1, FONT_BOLD, 11);
   Text("lv_v", XL + 4, y + 42, "Réel " + FmtVal(e, g_liveA) + "   ·   prévu " + FmtVal(e, g_liveF) + "   ·   précédent " + FmtVal(e, g_liveP)
        + "   ·   surprise " + SNum(g_liveZ, 1) + " σ", col, FONT_NUM, 8);
   string react = "";
   double r = CcyMove(c, g_liveT, TimeTradeServer() + 60, PERIOD_M1);
   if(r != EMPTY_VALUE && g_ev[e].nReact >= 8 && MathAbs(g_liveZ) > 0.5)
     {
      double ex = g_ev[e].beta * g_liveZ;
      react = " Réaction du " + CCY[c] + " : " + SNum(r, 2) + " % (habituelle ≈ " + SNum(ex, 2) + " %)"
              + (MathAbs(r) < 0.5 * MathAbs(ex) ? " : plus faible que d'habitude, l'info était déjà dans les prix." : (MathAbs(r) > 1.5 * MathAbs(ex) ? " : plus forte que d'habitude." : "."));
     }
   Wrap("lv_i", XL + 4, y + 60, Interpret(e, g_liveZ) + react, C_T1, FONT_TXT, 8, PW - 2 * XL - 8, 15, 2);
   return y + 96;
  }

void DrawPanel()
  {
   BeginPass();
   Rect("bg", 0, 0, PW, 100, C_BG, C_LINE);
   Rect("hd", 0, 0, PW, 46, C_HEAD, C_LINE);
   Text("brand", XL, 6, "FOREXAVERAGE · FONDAMENTAL", C_T2, FONT_BOLD, 7);
   string ttl = g_detail ? CCY[g_sel] + " · détail" : "Les 8 devises";
   Text("ttl", XL, 20, ttl, C_T1, FONT_BOLD, 13);
   MqlDateTime b;
   TimeToStruct(ServerToBenin(TimeTradeServer()), b);
   string sub = StringFormat("● direct · %02d:%02d Bénin · calendrier MT5", b.hour, b.min);
   int sx = XL + TW(ttl, FONT_BOLD, 13) + 10;
   Text("sub", sx, 25, Fit(sub, FONT_TXT, 8, PW - 232 - sx), C_BULL, FONT_TXT, 8);
   Btn("view", PW - 224, 12, 86, 22, g_detail ? "8 devises" : "Détail");
   if(g_detail)
     {
      Btn("prev", PW - 132, 12, 24, 22, "◀");
      Btn("next", PW - 104, 12, 24, 22, "▶");
     }
   Btn("min", PW - 34, 12, 22, 22, g_collapsed ? "+" : "–");
   int y = 46;
   if(g_loadStage < 8)
     {
      Text("msg", XL, y + 12, "Lecture du calendrier MT5 et étude d'impact : devise " + IntegerToString(g_loadStage + 1) + "/8…", C_T2, FONT_TXT, 9);
      y += 40;
      SetBgH(y);
      EndPass();
      return;
     }
   y = DrawLive(y);
   // lecture du jour
   Rect("rd_bg", 0, y, PW, 74, C_HEAD, C_LINE);
   Text("rd_l", XL, y + 7, "LECTURE DU JOUR", C_WARN, FONT_BOLD, 7);
   Wrap("rd", XL, y + 22, g_read, C_T1, FONT_TXT, 8, PW - 2 * XL, 15, 3);
   y += 74;
   if(g_collapsed)
     {
      SetBgH(y);
      EndPass();
      return;
     }
   if(g_detail)
      y = DrawDetail(y);
   else
      y = DrawMain(y);
   Text("foot", XL, y + 2, Fit("Interprétation selon des règles économiques classiques, pas une prévision · pas un conseil financier.", FONT_TXT, 7, PW - 2 * XL), C_T3, FONT_TXT, 7);
   y += 22;
   SetBgH(y);
   EndPass();
  }

int DrawMain(int y)
  {
   // classement des 8 devises
   y = SectionTitle("ct", y, "CLASSEMENT FONDAMENTAL", "score = surprises × impact appris + banque centrale");
   int cx[11];
   cx[0] = XL; cx[1] = 30; cx[2] = 70; cx[3] = 162; cx[4] = 216; cx[5] = 262; cx[6] = 308; cx[7] = 356; cx[8] = 502; cx[9] = 556; cx[10] = 600;
   string hd[11] = {"#","Dev.","Score","Surpr.","Infl.","Emploi","Croiss.","Banque centrale","Climat","Duel",""};
   for(int j = 0; j < 10; j++)
      Text("ch" + IntegerToString(j), cx[j], y, hd[j], C_T3, FONT_TXT, 7);
   y += 15;
   for(int r = 0; r < 8; r++)
     {
      int c = 0;
      for(int q = 0; q < 8; q++)
         if(g_rankF[q] == r)
            c = q;
      string id = "cr" + IntegerToString(r);
      Rect(id + "_ln", XL, y, PW - 2 * XL, 1, C_LINE, C_LINE);
      Text(id + "_r", cx[0], y + 5, IntegerToString(r + 1), C_T3, FONT_NUM, 8);
      Text(id + "_c", cx[1], y + 4, CCY[c], C_T1, FONT_BOLD, 9);
      DrawBar(id + "_s", cx[2], y + 9, 48, g_score[c]);
      Text(id + "_sv", cx[2] + 54, y + 5, SNum(g_score[c], 0), g_score[c] >= 0 ? C_BULL : C_BEAR, FONT_NUM, 8);
      Text(id + "_su", cx[3], y + 5, SNum(g_surp[c], 1) + " σ", g_surp[c] > 0.2 ? C_BULL : (g_surp[c] < -0.2 ? C_BEAR : C_T2), FONT_NUM, 8);
      for(int t = 0; t < 3; t++)
         Text(id + "_t" + IntegerToString(t), cx[4 + t] + 10, y + 4, Arrow(g_theme[c][t]), ACol(g_theme[c][t]), FONT_SYM, 9);
      Text(id + "_bc", cx[7], y + 5, Fit(RateTxt(c), FONT_TXT, 8, cx[8] - cx[7] - 8), C_T1, FONT_TXT, 8);
      Text(id + "_cl", cx[8], y + 5, g_clN > 0 ? SNum(g_clim[c], 0) : "·", g_clim[c] > 15 ? C_BULL : (g_clim[c] < -15 ? C_BEAR : C_T2), FONT_NUM, 8);
      Text(id + "_du", cx[9], y + 5, g_duelReady ? IntegerToString(g_wins[c]) + "/7" : "·", g_duelReady && g_wins[c] >= 5 ? C_BULL : (g_duelReady && g_wins[c] <= 2 ? C_BEAR : C_T2), FONT_NUM, 8);
      int ac = Accord(c);
      Text(id + "_ac", cx[10], y + 4, ac > 0 ? "✔" : (ac < 0 ? "✘" : "·"), ac > 0 ? C_BULL : (ac < 0 ? C_BEAR : C_T4), FONT_SYM, 9);
      y += 21;
     }
   y += 6;
   // climat de marché
   if(InpClimate)
     {
      y = SectionTitle("kt", y, "CLIMAT DE MARCHÉ · SYMBOLES DU COURTIER", IntegerToString(g_clN) + " symboles suivis");
      Text("k1", XL, y, g_riskTxt, g_risk > 0.4 ? C_BULL : (g_risk < -0.4 ? C_BEAR : C_T1), FONT_BOLD, 9);
      Text("k1b", XL + TW(g_riskTxt, FONT_BOLD, 9) + 10, y + 1, "(score " + SNum(g_risk, 2) + ")", C_T3, FONT_NUM, 8);
      y += 18;
      y += Wrap("k2", XL, y, g_climLine, C_T2, FONT_NUM, 8, PW - 2 * XL, 15, 2);
      Text("k3", XL, y, Fit(g_climImp, FONT_TXT, 8, PW - 2 * XL), C_T1, FONT_TXT, 8);
      y += 16;
      if(g_goldLine != "")
        {
         Text("k4", XL, y, Fit(g_goldLine, FONT_NUM, 8, PW - 2 * XL), C_T2, FONT_NUM, 8);
         y += 16;
        }
      y += 4;
     }
   // la paire du duel
   if(g_duelReady)
     {
      int s = g_order[0], w = g_order[7];
      int p = g_pi[s][w];
      bool sBase = (g_p[p].b == s);
      y = SectionTitle("pt", y, "LA PAIRE DU DUEL ET LE FONDAMENTAL");
      double diff = g_score[s] - g_score[w];
      string sup = (diff > 40) ? "fort" : (diff > 10 ? "modéré" : (diff < -10 ? "contraire" : "neutre"));
      string l1 = g_p[p].name + " · 1×1 · " + (sBase ? "ACHAT" : "VENTE") + " · appui fondamental " + sup + " (" + CCY[s] + " " + SNum(g_score[s], 0) + " contre " + CCY[w] + " " + SNum(g_score[w], 0) + ")";
      Text("p1", XL, y, Fit(l1, FONT_BOLD, 8, PW - 2 * XL), diff > 10 ? C_BULL : (diff < -10 ? C_BEAR : C_T1), FONT_BOLD, 8);
      y += 16;
      string l2 = (g_rateOk[s] && g_rateOk[w]) ? "Écart de taux " + SNum(g_rate[s] - g_rate[w], 2) + " pts en faveur du " + (g_rate[s] >= g_rate[w] ? CCY[s] : CCY[w]) : "Écart de taux : taux inconnu";
      l2 += " · climat " + CCY[s] + " " + SNum(g_clim[s], 0) + " / " + CCY[w] + " " + SNum(g_clim[w], 0);
      Text("p2", XL, y, Fit(l2, FONT_TXT, 8, PW - 2 * XL), C_T2, FONT_TXT, 8);
      y += 16;
      string risk = "";
      datetime nx = 0;
      int nc = -1;
      if(g_nextHigh[s] > 0)
        {
         nx = g_nextHigh[s];
         nc = s;
        }
      if(g_nextHigh[w] > 0 && (nx == 0 || g_nextHigh[w] < nx))
        {
         nx = g_nextHigh[w];
         nc = w;
        }
      risk = (nc >= 0) ? "Prochaine annonce forte : " + CCY[nc] + " à " + BeninHM(nx) + " (" + Countdown(nx) + ")" : "Pas d'annonce forte sur ces deux devises dans les " + IntegerToString(InpAgendaHours) + " h.";
      Text("p3", XL, y, Fit(risk, FONT_TXT, 8, PW - 2 * XL), nc >= 0 ? C_WARN : C_T2, FONT_TXT, 8);
      y += 20;
     }
   // agenda
   y = DrawAgenda(y, -1, 7);
   return y;
  }

int DrawAgenda(int y, const int onlyCcy, const int maxRows)
  {
   y = SectionTitle("at", y, onlyCcy < 0 ? "AGENDA · PROCHAINES " + IntegerToString(InpAgendaHours) + " H" : "PROCHAINES ANNONCES · " + CCY[onlyCcy], "importance ●●● forte · ●●○ moyenne");
   int ax[6];
   ax[0] = XL; ax[1] = 52; ax[2] = 90; ax[3] = 300; ax[4] = 340; ax[5] = 420;
   int rows = 0;
   for(int i = 0; i < g_agN && rows < maxRows; i++)
     {
      int e = g_ag[i].ev, c = g_ev[e].ccy;
      if(onlyCcy >= 0 && c != onlyCcy)
         continue;
      string id = "ag" + IntegerToString(rows);
      bool high = (g_ev[e].imp >= CALENDAR_IMPORTANCE_HIGH || g_ev[e].isRate);
      Text(id + "_t", ax[0], y, BeninHM(g_ag[i].t), C_T1, FONT_NUM, 8);
      Text(id + "_c", ax[1], y, CCY[c], C_T1, FONT_BOLD, 8);
      Text(id + "_n", ax[2], y, Fit(g_ev[e].name, FONT_TXT, 8, ax[3] - ax[2] - 6), C_T1, FONT_TXT, 8);
      Text(id + "_i", ax[3], y, high ? "●●●" : "●●○", high ? C_BEAR : C_WARN, FONT_SYM, 7);
      Text(id + "_f", ax[4], y, "prévu " + FmtVal(e, g_ag[i].fc), C_T2, FONT_NUM, 7);
      Text(id + "_d", XR, y, Countdown(g_ag[i].t), C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
      Text(id + "_s", ax[2], y + 14, Fit(Scenario(e, g_ag[i].fc), FONT_TXT, 7, PW - ax[2] - XL), C_T3, FONT_TXT, 7);
      y += 30;
      rows++;
     }
   if(rows == 0)
     {
      Text("ag_none", XL, y, "Aucune annonce importante prévue.", C_T3, FONT_TXT, 8);
      y += 16;
     }
   return y + 4;
  }

int DrawDetail(int y)
  {
   int c = g_sel;
   y = SectionTitle("dt", y, CCY[c] + " · RANG " + IntegerToString(g_rankF[c] + 1) + "/8 · SCORE " + SNum(g_score[c], 0)
                    + " · CLIMAT " + (g_clN > 0 ? SNum(g_clim[c], 0) : "·") + (g_duelReady ? " · DUEL " + IntegerToString(g_wins[c]) + "/7" : ""));
   // thèmes : les deux dernières publications de chaque thème
   for(int t = 0; t < 4; t++)
     {
      string id = "th" + IntegerToString(t);
      Rect(id + "_ln", XL, y, PW - 2 * XL, 1, C_LINE, C_LINE);
      Text(id + "_n", XL, y + 5, THN[t], C_T1, FONT_BOLD, 8);
      Text(id + "_a", XR, y + 4, Arrow(g_theme[c][t]) + " " + SNum(g_theme[c][t], 0), ACol(g_theme[c][t]), FONT_SYM, 8, ANCHOR_RIGHT_UPPER);
      int shown = 0;
      int yy = y + 5;
      int r1 = -1, r2 = -1;
      for(int i = 0; i < g_relN; i++)
        {
         int e = g_rel[i].ev;
         if(g_ev[e].ccy != c || SectorTheme(g_ev[e].sector) != t || g_rel[i].fc == EMPTY_VALUE)
            continue;
         if(r1 < 0 || g_rel[i].t > g_rel[r1].t)
           {
            r2 = r1;
            r1 = i;
           }
         else if(r2 < 0 || g_rel[i].t > g_rel[r2].t)
            r2 = i;
        }
      for(int k = 0; k < 2; k++)
        {
         int best = (k == 0) ? r1 : r2;
         if(best < 0)
            break;
         int e = g_rel[best].ev;
         string ln = Fit(g_ev[e].name, FONT_TXT, 8, 190) + "  " + FmtVal(e, g_rel[best].act) + " (prévu " + FmtVal(e, g_rel[best].fc) + ")  " + SNum(g_rel[best].z, 1) + " σ";
         Text(id + "_r" + IntegerToString(k), 110, yy, Fit(ln, FONT_TXT, 8, XR - 150), g_rel[best].z > 0.5 ? C_BULL : (g_rel[best].z < -0.5 ? C_BEAR : C_T2), FONT_TXT, 8);
         yy += 15;
         shown++;
        }
      if(shown == 0)
        {
         Text(id + "_r0", 110, yy, "Pas de publication récente avec prévision.", C_T3, FONT_TXT, 8);
         yy += 15;
        }
      y = yy + 4;
     }
   // banque centrale
   y = SectionTitle("bt", y, "BANQUE CENTRALE");
   string bc = RateTxt(c) + " · " + Pressure(c) + (g_rateOk[c] && g_rateNext[c] > 0 ? " · prochaine réunion : " + TimeToString(ServerToBenin(g_rateNext[c]), TIME_DATE) : "");
   Text("bc", XL, y, Fit(bc, FONT_TXT, 8, PW - 2 * XL), C_T1, FONT_TXT, 8);
   y += 20;
   // impact appris : les annonces qui font le plus bouger cette devise
   y = SectionTitle("it", y, "CE QUI FAIT BOUGER LE " + CCY[c] + " (IMPACT MESURÉ SUR " + IntegerToString(InpHistDays / 365) + " ANS)", "réaction moyenne pour une surprise de 1 σ");
   int idx[5];
   double bv[5];
   int nb = 0;
   for(int k = 0; k < 5; k++)
     {
      idx[k] = -1;
      bv[k] = 0;
     }
   for(int e = 0; e < g_evN; e++)
     {
      if(g_ev[e].ccy != c || g_ev[e].nReact < 8)
         continue;
      double v = g_ev[e].beta;
      for(int k = 0; k < 5; k++)
         if(idx[k] < 0 || v > bv[k])
           {
            for(int m = 4; m > k; m--)
              {
               idx[m] = idx[m - 1];
               bv[m] = bv[m - 1];
              }
            idx[k] = e;
            bv[k] = v;
            break;
           }
     }
   for(int k = 0; k < 5; k++)
     {
      if(idx[k] < 0)
         break;
      int e = idx[k];
      Text("im" + IntegerToString(k) + "_n", XL, y, Fit(g_ev[e].name, FONT_TXT, 8, 330), C_T1, FONT_TXT, 8);
      Text("im" + IntegerToString(k) + "_v", 360, y, SNum(g_ev[e].beta, 3) + " %", g_ev[e].beta > 0 ? C_BULL : C_T2, FONT_NUM, 8);
      Text("im" + IntegerToString(k) + "_c", XR, y, IntegerToString(g_ev[e].nReact) + " publications", C_T3, FONT_TXT, 7, ANCHOR_RIGHT_UPPER);
      y += 15;
      nb++;
     }
   if(nb == 0)
     {
      Text("im_none", XL, y, "Historique M15 insuffisant pour mesurer l'impact (il se complète au fil des rechargements).", C_T3, FONT_TXT, 8);
      y += 15;
     }
   y += 6;
   y = DrawAgenda(y, c, 5);
   return y;
  }

//==================================================================
//  CYCLE DE VIE
//==================================================================
datetime g_lastScore = 0, g_lastAgenda = 0;

void FullReload()
  {
   g_evN = 0;
   g_relN = 0;
   ArrayResize(g_ev, 0);
   ArrayResize(g_rel, 0);
   for(int c = 0; c < 8; c++)
      g_rateOk[c] = false;
   g_loadStage = 0;
  }

void RunAll()
  {
   datetime now = TimeTradeServer();
   if(g_loadStage < 8)
     {
      LoadCurrency(g_loadStage);
      g_loadStage++;
      if(g_loadStage == 8)
        {
         if(g_chg == 0)
           {
            MqlCalendarValue tmp[];
            CalendarValueLast(g_chg, tmp);
           }
         ComputeDuel();
         if(InpClimate)
            ComputeClimate();
         ComputeScores();
         BuildAgenda();
         BuildReading();
         g_lastFull = now;
         g_lastScore = now;
         g_lastAgenda = now;
        }
      if(!g_drag)
         DrawPanel();
      return;
     }
   ComputeDuel();
   if(InpClimate)
      ComputeClimate();
   bool fresh = CheckReleases();
   if(fresh || now - g_lastScore >= 600)
     {
      ComputeScores();
      g_lastScore = now;
     }
   if(fresh || now - g_lastAgenda >= 300)
     {
      BuildAgenda();
      g_lastAgenda = now;
     }
   else
      for(int c = 0; c < 8; c++)
        {
         GlobalVariableSet("FAF_score_" + CCY[c], g_score[c]);
         GlobalVariableSet("FAF_clim_" + CCY[c], g_clim[c]);
        }
   BuildReading();
   CheckUpcoming();
   if(now - g_lastFull >= InpReloadHours * 3600)
      FullReload();
   if(!g_drag)
      DrawPanel();
   if(g_toastT > 0 && InpToastSec > 0 && TimeLocal() - g_toastT >= InpToastSec)
      CloseToast();
  }

int OnInit()
  {
   g_k = MathMax(0.7, MathMin(1.5, InpPanelScale / 100.0));
   int dpi = (int)TerminalInfoInteger(TERMINAL_SCREEN_DPI);
   g_dpiK = (InpTextFix > 0) ? InpTextFix / 100.0 : ((dpi > 96) ? dpi / 96.0 : 1.0);
   LoadPos();
   ChartSetInteger(0, CHART_EVENT_MOUSE_MOVE, true);
   BuildPairs();
   if(InpClimate)
      DetectClimate();
   ArrayInitialize(g_clim, 0);
   FullReload();
   IndicatorSetString(INDICATOR_SHORTNAME, "ForexAverage Fondamental");
   EventSetTimer(2);
   DrawPanel();
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   if(g_drag)
      ChartSetInteger(0, CHART_MOUSE_SCROLL, true);
   DeleteAll();
   ObjectsDeleteAll(0, TPFX);
   ChartRedraw();
  }

void OnTimer() { RunAll(); }

int OnCalculate(const int rates_total, const int prev_calculated, const datetime &time[], const double &open[],
                const double &high[], const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
  {
   return rates_total;
  }

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_MOUSE_MOVE)
     {
      OnMouse((int)lparam, (int)dparam, (uint)StringToInteger(sparam));
      return;
     }
   if(id == CHARTEVENT_CHART_CHANGE)
     {
      ClampPos();
      MoveAll();
      return;
     }
   if(id != CHARTEVENT_OBJECT_CLICK)
      return;
   if(sparam == TPFX + "ok")
     {
      CloseToast();
      return;
     }
   bool redraw = true;
   if(sparam == PFX + "view")
      g_detail = !g_detail;
   else if(sparam == PFX + "min")
      g_collapsed = !g_collapsed;
   else if(sparam == PFX + "prev")
      g_sel = (g_sel + 7) % 8;
   else if(sparam == PFX + "next")
      g_sel = (g_sel + 1) % 8;
   else
      redraw = false;
   if(redraw)
     {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      DrawPanel();
     }
  }
//+------------------------------------------------------------------+
