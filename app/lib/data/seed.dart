/// Juego genérico de categorías para una hucha nueva (SPEC §5). El usuario lo edita a su gusto.
///
/// Cada entrada: clave de icono, índice de color, nombre (es, en), subcategorías (es, en).
class SeedCategory {
  final String icon;
  final int color;
  final String es;
  final String en;
  final List<(String, String, String)> subs; // (es, en, icono)
  const SeedCategory(this.icon, this.color, this.es, this.en, [this.subs = const []]);

  String name(String locale) => locale == 'en' ? en : es;
}

/// Índices de color de categoría (ver `ui/theme.dart` → `categoryColors`).
abstract final class CatColor {
  static const coral = 0, blue = 1, amber = 2, green = 3, violet = 4, pink = 5, grey = 6;
}

const expenseSeed = <SeedCategory>[
  SeedCategory('food', CatColor.coral, 'Comida', 'Food', [
    ('Supermercado', 'Groceries', 'cart'), ('Restaurantes', 'Restaurants', 'restaurant'), ('Cafés', 'Coffee', 'coffee'), ('A domicilio', 'Delivery', 'delivery'),
  ]),
  SeedCategory('car', CatColor.blue, 'Transporte', 'Transport', [
    ('Combustible', 'Fuel', 'fuel'), ('Transporte público', 'Public transport', 'bus'), ('Aparcamiento', 'Parking', 'parking'),
    ('Peajes', 'Tolls', 'toll'), ('Taxi', 'Taxi', 'taxi'),
  ]),
  SeedCategory('wrench', CatColor.blue, 'Vehículo', 'Vehicle', [
    ('Seguro', 'Insurance', 'insurance'), ('Mantenimiento', 'Maintenance', 'maintenance'), ('ITV', 'Inspection', 'inspection'), ('Multas', 'Fines', 'fine'),
  ]),
  SeedCategory('home', CatColor.green, 'Casa', 'Home', [
    ('Alquiler o hipoteca', 'Rent or mortgage', 'key'), ('Luz', 'Electricity', 'bolt'), ('Agua', 'Water', 'water'), ('Gas', 'Gas', 'flame'),
    ('Internet', 'Internet', 'wifi'), ('Reparaciones', 'Repairs', 'handyman'),
  ]),
  SeedCategory('heart', CatColor.pink, 'Salud', 'Health', [
    ('Farmacia', 'Pharmacy', 'pharmacy'), ('Médico', 'Doctor', 'doctor'), ('Gimnasio', 'Gym', 'gym'),
  ]),
  SeedCategory('ticket', CatColor.violet, 'Ocio', 'Leisure', [
    ('Salidas', 'Going out', 'party'), ('Viajes', 'Travel', 'flight'), ('Cine y eventos', 'Movies & events', 'movie'),
    ('Suscripciones', 'Subscriptions', 'subscription'),
  ]),
  SeedCategory('bag', CatColor.amber, 'Compras', 'Shopping', [
    ('Ropa', 'Clothes', 'clothes'), ('Tecnología', 'Tech', 'devices'), ('Hogar', 'Household', 'chair'),
  ]),
  SeedCategory('book', CatColor.amber, 'Educación', 'Education', [('Cursos', 'Courses', 'school'), ('Libros', 'Books', 'books')]),
  SeedCategory('paw', CatColor.pink, 'Mascotas', 'Pets', [('Comida', 'Food', 'petfood'), ('Veterinario', 'Vet', 'vet')]),
  SeedCategory('gift', CatColor.violet, 'Regalos', 'Gifts'),
  SeedCategory('receipt', CatColor.grey, 'Impuestos', 'Taxes', [('Impuestos', 'Taxes', 'tax'), ('Comisiones', 'Fees', 'percent')]),
  SeedCategory('dots', CatColor.grey, 'Otros', 'Other'),
];

const incomeSeed = <SeedCategory>[
  SeedCategory('briefcase', CatColor.green, 'Salario', 'Salary'),
  SeedCategory('trend', CatColor.blue, 'Intereses', 'Interest', [
    ('Cuentas remuneradas', 'Savings interest', 'savings'), ('Dividendos', 'Dividends', 'dividend'), ('Cripto', 'Crypto', 'bitcoin'),
  ]),
  SeedCategory('tag', CatColor.amber, 'Ventas', 'Sales'),
  SeedCategory('gift', CatColor.violet, 'Regalos', 'Gifts'),
  SeedCategory('undo', CatColor.pink, 'Devoluciones', 'Refunds'),
  SeedCategory('dots', CatColor.grey, 'Otros', 'Other'),
];

/// Cuentas iniciales de una hucha nueva.
const accountSeed = <(String icon, String es, String en)>[
  ('cash', 'Efectivo', 'Cash'),
  ('bank', 'Banco', 'Bank'),
];

const systemCategories = <(String key, String es, String en)>[
  ('opening', 'Saldo inicial', 'Opening balance'),
  ('adjustment', 'Ajuste de saldo', 'Balance adjustment'),
];
