<?php

namespace Tests\Feature;

use App\Models\Encomienda;
use App\Models\User;
use Database\Seeders\DatabaseSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/**
 * Pruebas de humo del flujo principal: cada rol ve sus pantallas
 * y recibe 403 en las ajenas; recepción registra una encomienda
 * y la consulta pública responde.
 */
class EncomiendasSmokeTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        $this->seed(DatabaseSeeder::class);
    }

    private function usuario(string $role): User
    {
        return User::factory()->create(['role' => $role]);
    }

    public function test_consulta_publica_responde(): void
    {
        $this->get('/')->assertOk();
        $this->post('/consultar', ['documento' => '123'])->assertOk();
    }

    public function test_admin_ve_todas_las_pantallas(): void
    {
        $admin = $this->usuario('admin');

        foreach (['encomiendas.index', 'encomiendas.create', 'encomiendas.estacion', 'encomiendas.ajustes',
            'dependencias.index', 'dependencias.create', 'usuarios.index', 'usuarios.create',
            'colaboradores.index', 'colaboradores.create', 'profile.edit'] as $ruta) {
            $this->actingAs($admin)->get(route($ruta))->assertOk();
        }

        $this->actingAs($admin)->get(route('encomiendas.exportar'))->assertOk();
    }

    public function test_recepcion_no_entra_a_pantallas_administrativas(): void
    {
        $recepcion = $this->usuario('recepcion');

        $this->actingAs($recepcion)->get(route('dashboard'))->assertRedirect(route('encomiendas.create'));
        $this->actingAs($recepcion)->get(route('encomiendas.create'))->assertOk();
        $this->actingAs($recepcion)->get(route('encomiendas.index'))->assertForbidden();
        $this->actingAs($recepcion)->get(route('usuarios.index'))->assertForbidden();
    }

    public function test_administrativa_no_registra_ni_administra_usuarios(): void
    {
        $administrativa = $this->usuario('administrativa');

        $this->actingAs($administrativa)->get(route('encomiendas.index'))->assertOk();
        $this->actingAs($administrativa)->get(route('encomiendas.create'))->assertForbidden();
        $this->actingAs($administrativa)->get(route('usuarios.index'))->assertForbidden();
    }

    public function test_recepcion_registra_una_encomienda(): void
    {
        $this->actingAs($this->usuario('recepcion'))->post(route('encomiendas.store'), [
            'fecha' => now()->toDateString(),
            'tipo' => 'Paquete',
            'descripcion' => 'Caja de prueba',
            'colaborador_cedula' => '1000000001',
            'colaborador_nombre' => 'Colaborador Prueba',
            'colaborador_correo' => 'colaborador@example.com',
        ])->assertRedirect();

        $encomienda = Encomienda::sole();
        $this->assertSame('recibida', $encomienda->estado);
        $this->assertCount(1, $encomienda->historial);
    }
}
