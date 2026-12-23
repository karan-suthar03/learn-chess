package main

import "math"

// Glicko-2 ratings (Glickman, http://www.glicko.net/glicko/glicko2.pdf), the
// same as lib/progress/glicko2.dart in the app. Each game is its own rating
// period, as on Lichess.

const (
	glickoScale = 173.7178
	glickoTau   = 0.5
	// A rating whose deviation is at or over this shows with a "?".
	glickoSettledRD = 110
)

// glicko is one rating, stored in JSON as {"r", "rd", "v", "n"}; n counts the
// rated games played at that speed.
type glicko struct {
	R  float64 `json:"r"`
	RD float64 `json:"rd"`
	V  float64 `json:"v"`
	N  int     `json:"n"`
}

func newGlicko() glicko { return glicko{R: 1500, RD: 350, V: 0.06} }

func (g glicko) settled() bool { return g.RD < glickoSettledRD }

func glickoG(phi float64) float64 {
	return 1 / math.Sqrt(1+3*phi*phi/(math.Pi*math.Pi))
}

// expected is the expected score against opp.
func (g glicko) expected(opp glicko) float64 {
	mu := (g.R - 1500) / glickoScale
	muJ := (opp.R - 1500) / glickoScale
	return 1 / (1 + math.Exp(-glickoG(opp.RD/glickoScale)*(mu-muJ)))
}

// update returns the rating after one game against opp with score 1 (win),
// 0.5 (draw) or 0 (loss).
func (g glicko) update(opp glicko, score float64) glicko {
	mu := (g.R - 1500) / glickoScale
	phi := g.RD / glickoScale
	muJ := (opp.R - 1500) / glickoScale
	phiJ := opp.RD / glickoScale
	gj := glickoG(phiJ)
	e := 1 / (1 + math.Exp(-gj*(mu-muJ)))
	v := 1 / (gj * gj * e * (1 - e))
	deltaSum := gj * (score - e)
	delta := v * deltaSum

	// New volatility (Illinois algorithm).
	a := math.Log(g.V * g.V)
	f := func(x float64) float64 {
		ex := math.Exp(x)
		num := ex * (delta*delta - phi*phi - v - ex)
		den := 2 * math.Pow(phi*phi+v+ex, 2)
		return num/den - (x-a)/(glickoTau*glickoTau)
	}
	const eps = 0.000001
	A := a
	var B float64
	if delta*delta > phi*phi+v {
		B = math.Log(delta*delta - phi*phi - v)
	} else {
		k := 1.0
		for f(a-k*glickoTau) < 0 {
			k++
		}
		B = a - k*glickoTau
	}
	fA, fB := f(A), f(B)
	for math.Abs(B-A) > eps {
		C := A + (A-B)*fA/(fB-fA)
		fC := f(C)
		if fC*fB <= 0 {
			A, fA = B, fB
		} else {
			fA /= 2
		}
		B, fB = C, fC
	}
	newVol := math.Exp(A / 2)
	phiStar := math.Sqrt(phi*phi + newVol*newVol)
	newPhi := 1 / math.Sqrt(1/(phiStar*phiStar)+1/v)
	newMu := mu + newPhi*newPhi*deltaSum
	return glicko{
		R:  newMu*glickoScale + 1500,
		RD: math.Max(30, newPhi*glickoScale),
		V:  newVol,
		N:  g.N + 1,
	}
}
